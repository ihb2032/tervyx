# `ihb2032/tervyx/small_vec` — Inline Small Vectors, Fixed-Cap Vector & Inline BitSet

## 1. Purpose, Cross-Language Selection & Tradeoffs

AST child lists, graph adjacency lists, HTTP header buckets, and small integer
flag sets typically hold `0..=8` elements or bit indices in `0..63`. Allocating
a separate heap array per short-lived instance creates avoidable GC and
allocator pressure. `ihb2032/tervyx/small_vec` provides 4 low-allocation
containers sharing the unified Sequence & Set vocabulary
([api_conventions.md](../api_conventions.md)):

- **Cross-language design influences**:
  - **C++ (LLVM `SmallVector` / Folly `small_vector`) & Rust (`smallvec`)**: `@small_vec.SmallVec4` and `@small_vec.SmallVec8` store up to 4 or 8 elements inline inside struct fields, spilling transparently to `Array[T]` when exceeded and supporting `shrink_to_inline()`.
  - **C++ (`boost::container::static_vector`) & Rust (`arrayvec`)**: `@small_vec.StaticVec` allocates a single fixed-capacity `UninitializedArray[T]` at construction and exposes capacity bounds explicitly through `try_push -> Bool`.
  - **LLVM `SmallBitVector` / Rust `smallbitvec`**: `@small_vec.SmallBitSet` stores bits `0..63` inline in a single `UInt64`, spilling to `FixedArray[UInt64]` when a bit `>= 64` is inserted or `capacity > 64` is requested, with zero-allocation wordwise `union_with` / `intersect_with` / `difference_with` and hardware `ctz`/`popcnt` operations.
  - **Go (`Append`-into-dst) & Rust (`retain`)**: Unified `append_to(dst)`, `drain_into(dst)`, `retain(pred)`, and positive `is_inline()` predicate.
- **Rejected alternatives**:
  - **Generic `SmallVec[T, N]`**: MoonBit does not have const-generic struct field expansion; providing `SmallVec4` and `SmallVec8` covers the two most common inline thresholds with zero array-header indirection.

## 2. MoonBit Data Layout & Multi-Backend Tradeoffs

- **`StaticVec[T]` (`UninitializedArray[T]`)**: Uses MoonBit 1.0's public `UninitializedArray[T]` (the same backing primitive used by `moonbitlang/core` `Array[T]`). Construction is `O(1)` without an `O(cap)` `None`-fill loop, `clear()` is `O(1)`, and `get`/`set`/`pop`/`swap_remove`/`retain`/`iter`/`each` perform zero `Option` boxing or tagging checks. Popped slots follow `core` `Array`'s retention model (overwritten on reuse or released when the `StaticVec` is dropped).
- **`SmallVec4[T]` / `SmallVec8[T]`**: MoonBit 1.0 does not expose a value-type `MaybeUninit[T]` for struct scalar fields (`UnsafeMaybeUninit` is compiler-private), so inline struct fields (`e0..e3` / `e0..e7`) use `T?` to stay heap-free; once spilled, `heap : Array[T]?` uses `UninitializedArray[T]`. Inlining slot dispatch directly inside `push` and `get` and bypassing repeated `heap` checks during inline construction allows both `SmallVec4` and `SmallVec8` to beat `Array` across `wasm`, `wasm-gc`, `js`, and `native`.
- **`SmallBitSet`**: Inline operations compile to single 64-bit register ops on `wasm`, `wasm-gc`, and `native`, outperforming hash-based integer sets by an order of magnitude.

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`small_vec/small_bitset.mbt` + `small_vec/proof.mbtp`, `proof_enabled = true`)**:
  - `bitset_words_for` (called directly by `SmallBitSet::SmallBitSet`): Z3 proves `capacity <= 64` yields `0` (inline mode), and `capacity > 64` yields the minimal word count `words >= 2` satisfying `(words - 1) * 64 < capacity <= words * 64`.
  - `clamp_nonneg` (called directly by `StaticVec::StaticVec` and `SmallBitSet::next_one`): Z3 proves `res >= 0` and non-negative inputs are preserved unchanged.
  - `bitset_addr` (called directly by `SmallBitSet::next_one`): Z3 proves `(word, offset)` satisfies `word >= 0`, `0 <= offset < 64`, and `word * 64 + offset == bit`.
  - Scope note: `SmallVec4`, `SmallVec8`, `StaticVec`, and `SmallBitSet` contain `mut` fields, which `moonc-prove 1.0.0-rc1` (`[4207]`) does not yet allow directly inside contracted methods. Container methods are covered by 4-backend tests with 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/small_vec --target all --release`.

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_small_vec4_push4_inline` | `60.84 ns` | `24.59 ns` | `19.39 ns` | `22.31 ns` |
| `bench_array_push4_core` | `98.59 ns` | `32.57 ns` | `34.35 ns` | `24.27 ns` |
| `bench_small_vec8_push8_inline` | `75.65 ns` | `35.13 ns` | `14.04 ns` | `22.50 ns` |
| `bench_array_push8_core` | `101.53 ns` | `49.95 ns` | `36.48 ns` | `26.28 ns` |
| `bench_small_bitset_inline_ops` | `81.68 ns` | `51.27 ns` | `263.58 ns` | `19.85 ns` |
| `bench_map_int_set_core` | `983.37 ns` | `350.48 ns` | `419.78 ns` | `352.76 ns` |

### Takeaways & Guidance

- **`SmallVec4`**: Beats `Array` across the 4 backends (`js` **1.77×**, `wasm` **1.62×**, `wasm-gc` **1.32×**, `native` **1.09×**) — preferred default for short `0..=4` sequences.
- **`SmallVec8`**: Beats `Array` across the 4 backends (`js` **2.60×**, `wasm-gc` **1.42×**, `wasm` **1.34×**, `native` **1.17×**) — strong fit when median length is `5..=8`.
- **`SmallBitSet`**: **17.8×** faster than `core/Map` on `native`, **12.0×** on `wasm`, **6.84×** on `wasm-gc`, and **1.59×** on `js`.
