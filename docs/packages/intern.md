# `ihb2032/tervyx/intern` — Zero-Allocation-on-Hit Interning (`Symbol`, `StringInterner`, `BytesInterner`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

Compilers, lexers, JSON/SQL parsers, binary protocol decoders, and columnar
dictionary encoders repeatedly encounter the same identifier or header slices
inside larger input buffers. Interning replaces variable-length strings and
byte slices with compact 32-bit `#valtype Symbol` handles, cutting memory usage
and turning slice equality into a single integer comparison.
`ihb2032/tervyx/intern` ships `@intern.Symbol`, `@intern.StringInterner`, and
`@intern.BytesInterner` (depending on `ihb2032/tervyx/internal/simd_probe` on
`wasm`/`native` with zero third-party dependencies):

- **Cross-language design influences**:
  - **Rust `lasso` / `string-interner` & LLVM `StringPool`**: separates dense
    contiguous `strings` storage (`O(1)` `resolve(sym)`) from a sparse hash
    index that probes borrowed slices (`StringView`) directly, avoiding heap
    allocations on repeated hits.
  - **Go 1.23 `unique` & Zig `StringInternPool`**: canonicalizes values into
    compact integer handles (`#valtype Symbol`) that work directly as `Map` keys
    and parallel side-table indices (`sym.index()`).
  - **Abseil SwissTable (`7/8` load, append-only)**: because interners do not
    delete individual keys, the sparse index contains zero `CTRL_DELETED`
    tombstones, enabling an unconditional 1-load home-bucket fast path for both
    hits and misses.
- **Tradeoffs**:
  - `StringInterner` and `BytesInterner` are append-only (supporting `clear()`
    to reset the entire pool, not per-symbol deletion). That keeps `Symbol`
    indices dense and stable (`0..<length()`) and avoids tombstone probe
    degradation.
  - For callers that already own a `String` or `Bytes`, `intern_string(s)` and
    `intern_bytes(b)` store the owned value directly on a miss without copying.

## 2. MoonBit Data Layout & Multi-Backend Optimization

- **Unboxed `#valtype Symbol` (`intern/symbol.mbt`)**:
  - Encodes `Symbol::null()` as `0` and live indices `0..2^27 - 1` as
    `index + 1` in a single `Int32` (zero heap boxing, zero `>>> 0` coercions
    on `js`, insertion-ordered `Compare`).
- **Zero-`BigInt` 32-bit slice hashing (`intern/intern_common.mbt`)**:
  - `hash_string_view32` processes 2 UTF-16 code units (32 bits) per iteration
    and `hash_bytes_view32` processes 4 bytes (32 bits) per iteration, both
    finishing with a Murmur3 `fmix32` finalizer to produce full-avalanche H1/H2
    bits with zero `BigInt` allocations on `js` and zero slice copies on the 4
    targets.
- **Target-specialized probing (`intern/probe_simd.mbt` vs `intern/probe_scalar.mbt`)**:
  - `wasm` / `native`: 1-load home-bucket fast path for hits and empty misses,
    falling back to 16-byte `V128` SIMD group matching on collisions.
  - `wasm-gc` / `js`: fused H2-tagged linear probing stopping at the first
    `CTRL_EMPTY` byte.
  - Cached 32-bit `hashes` reject false H2 tag matches before reading string
    code units and make `rehash` zero-rehash.
- **Target-specialized `String` vs `StringView` equality (`intern/str_eq_std.mbt` vs `intern/str_eq_js.mbt`)**:
  - `wasm` / `wasm-gc` / `native` (`intern/str_eq_std.mbt`): compares
    `stored[:] == view` directly with zero allocations (lowering to native bulk
    comparison on `native`, cutting hit latency from `30.38 µs` to `15.91 µs`).
  - `js` (`intern/str_eq_js.mbt`): compares `stored == view.to_owned()` after
    an `O(1)` length check so V8 uses a zero-copy `SlicedString` + native C++
    `===` rather than a JS `charCodeAt` loop (cutting hit latency from
    `86.96 µs` to `64.28 µs`).

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`intern/symbol.mbt` + `intern/intern_common.mbt` + `intern/proof.mbtp`, `proof_enabled = true`, 10 proved goals)**:
  - `Symbol::null` & `Symbol::is_null`: prove `Symbol::null().is_null() == true`
    and `raw == 0` characterization.
  - `symbol_from_index`, total `Symbol::index` (`raw <= 0 -> -1`), &
    `lemma symbol_roundtrip`: prove the exact bijection
    `symbol_from_index(idx).index() == idx` for `0 <= idx < 2^27`,
    `!symbol_from_index(idx).is_null()`, and `Symbol::null().index() == -1`.
  - `intern_max_load` & `lemma intern_empty_slot_exists`: proves
    `0 < cap - cap / 8 < cap` for `16 <= cap <= 2^28`, guaranteeing at least one
    `CTRL_EMPTY` slot for probe termination.
  - `intern_reserve_target`, `intern_next_bucket_cap`, & iterative
    `intern_next_pow2_cap`: prove overflow-safe target sizing, exact
    power-of-two growth (`intern_is_pow2(res)`) within `[16, 2^28]`, and the
    `7/8` load bound.
  - Unit tests (`intern/string_interner_test.mbt`,
    `intern/string_interner_wbtest.mbt`, `intern/bytes_interner_test.mbt`,
    `intern/bytes_interner_wbtest.mbt`) verify slice interning (ASCII, Unicode,
    and binary NUL/high bytes), 2,000-step model equivalence against `Map`,
    rehash & `reserve` & `clear`, and forced multi-group 16-byte SIMD/scalar
    collision traversal with 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc2+ca74ebe6d`, `moon bench -p ihb2032/tervyx/intern --target all --release`.

`StringInterner` vs `Map[String, Int32]` + `Array[String]` (1,000 identifier slices):

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_string_interner_hit_views_1000` | `33.40 µs` | `32.43 µs` | `72.12 µs` | `18.28 µs` |
| `bench_core_map_intern_hit_views_1000` | `124.33 µs` | `84.84 µs` | `77.85 µs` | `37.21 µs` |
| `bench_string_interner_insert_unique_1000` | `105.15 µs` | `65.18 µs` | `53.24 µs` | `24.98 µs` |
| `bench_core_map_intern_unique_1000` | `178.08 µs` | `86.63 µs` | `103.69 µs` | `70.65 µs` |
| `bench_string_interner_resolve_1000` | `3.28 µs` | `1.14 µs` | `1.83 µs` | `1.27 µs` |

### `BytesInterner` vs `Map[Bytes, Int32]` + `Array[Bytes]` (1,000 byte-slice tokens)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_bytes_interner_hit_views_1000` | `28.51 µs` | `29.67 µs` | `38.26 µs` | `15.88 µs` |
| `bench_core_map_bytes_hit_views_1000` | `56.73 µs` | `43.37 µs` | `98.12 µs` | `36.61 µs` |
| `bench_bytes_interner_insert_unique_1000` | `62.55 µs` | `36.83 µs` | `80.03 µs` | `29.12 µs` |
| `bench_core_map_bytes_unique_1000` | `108.61 µs` | `48.90 µs` | `133.27 µs` | `52.56 µs` |

### Takeaways & Guidance

- **Repeated `StringView` interning hits (`hit_views_1000`)**: Beats
  `core/Map[String, Int32]` across the 4 targets — **3.72×** on `wasm`
  (`33.40 µs`), **2.62×** on `wasm-gc` (`32.43 µs`), **2.04×** on `native`
  (`18.28 µs`, `18.3 ns`/hit), and **1.08×** on `js` (`72.12 µs`).
- **Unique string insertion (`insert_unique_1000`)**: Append-only SwissTable
  beats `core/Map` across the 4 targets — **2.83×** on `native` (`24.98 µs`),
  **1.95×** on `js` (`53.24 µs`), **1.69×** on `wasm` (`105.15 µs`), and
  **1.33×** on `wasm-gc` (`65.18 µs`).
- **`O(1)` symbol resolution (`resolve_1000`)**: Direct contiguous array
  indexing runs in `1.14–1.83 µs` (`1.1–1.8 ns`/lookup) on `wasm-gc`, `native`,
  and `js`, and `3.28 µs` on `wasm`.
- **Repeated `BytesView` interning (`BytesInterner`)**: Beats
  `Map[Bytes, Int32]` across the 4 targets on both hits (**2.56×** on `js` at
  `38.26 µs`, **2.31×** on `native` at `15.88 µs`, **1.99×** on `wasm`,
  **1.46×** on `wasm-gc`) and unique insertions (**1.80×** on `native`,
  **1.74×** on `wasm`, **1.67×** on `js`, **1.33×** on `wasm-gc`).
