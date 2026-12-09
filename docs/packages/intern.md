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
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/intern --target all --release`.

`StringInterner` vs `Map[String, Int32]` + `Array[String]` (1,000 identifier slices):

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_string_interner_hit_views_1000` | `30.92 µs` | `32.35 µs` | `64.28 µs` | `15.91 µs` |
| `bench_core_map_intern_hit_views_1000` | `113.63 µs` | `80.24 µs` | `73.08 µs` | `33.69 µs` |
| `bench_string_interner_insert_unique_1000` | `92.76 µs` | `63.39 µs` | `42.71 µs` | `22.93 µs` |
| `bench_core_map_intern_unique_1000` | `157.47 µs` | `86.42 µs` | `98.17 µs` | `60.96 µs` |
| `bench_string_interner_resolve_1000` | `9.46 µs` | `1.12 µs` | `1.68 µs` | `1.21 µs` |

### `BytesInterner` vs `Map[Bytes, Int32]` + `Array[Bytes]` (1,000 byte-slice tokens)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_bytes_interner_hit_views_1000` | `27.51 µs` | `28.17 µs` | `37.12 µs` | `14.66 µs` |
| `bench_core_map_bytes_hit_views_1000` | `59.04 µs` | `41.41 µs` | `91.94 µs` | `32.65 µs` |
| `bench_bytes_interner_insert_unique_1000` | `59.46 µs` | `36.01 µs` | `77.31 µs` | `26.96 µs` |
| `bench_core_map_bytes_unique_1000` | `95.55 µs` | `44.03 µs` | `122.98 µs` | `48.38 µs` |

### Takeaways & Guidance

- **Repeated `StringView` interning hits (`hit_views_1000`)**: Beats
  `core/Map[String, Int32]` across the 4 targets — **3.68×** on `wasm`
  (`30.92 µs`), **2.48×** on `wasm-gc` (`32.35 µs`), **2.12×** on `native`
  (`15.91 µs`, `15.9 ns`/hit), and **1.14×** on `js` (`64.28 µs`).
- **Unique string insertion (`insert_unique_1000`)**: Append-only SwissTable
  beats `core/Map` across the 4 targets — **2.66×** on `native` (`22.93 µs`),
  **2.30×** on `js` (`42.71 µs`), **1.70×** on `wasm` (`92.76 µs`), and
  **1.36×** on `wasm-gc` (`63.39 µs`).
- **`O(1)` symbol resolution (`resolve_1000`)**: Direct contiguous array
  indexing runs in `1.12–1.68 µs` (`1.1–1.7 ns`/lookup) on `wasm-gc`, `native`,
  and `js`.
- **Repeated `BytesView` interning (`BytesInterner`)**: Beats
  `Map[Bytes, Int32]` across the 4 targets on both hits (**2.48×** on `js` at
  `37.12 µs`, **2.23×** on `native` at `14.66 µs`, **2.15×** on `wasm`,
  **1.47×** on `wasm-gc`) and unique insertions (**1.79×** on `native`,
  **1.61×** on `wasm`, **1.59×** on `js`, **1.22×** on `wasm-gc`).
