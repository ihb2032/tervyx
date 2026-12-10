# `ihb2032/tervyx/flat_map` — SwissTable Maps, Unboxed `IntMap` / `IntSet` & `SortedFlatMap`

## 1. Purpose, Cross-Language Selection & Tradeoffs

Symbol tables, request caches, integer-ID registries, and read-heavy small
ordered maps benefit strongly from flat contiguous memory layouts.
`ihb2032/tervyx/flat_map` provides 5 flat-array containers conforming to the
unified Map & Set vocabulary ([api_conventions.md](../api_conventions.md)):

- **Cross-language design influences**:
  - **C++ (Abseil `flat_hash_map` / Folly `F14`) & Rust (`hashbrown`)**: `@flat_map.FlatHashMap` and `@flat_map.FlatHashSet` use open-addressed SwissTable metadata (`ctrl : FixedArray[Byte]` storing `CTRL_EMPTY = 0x80`, `CTRL_DELETED = 0xFE`, or 7-bit `H2` fingerprints) with `7/8` (87.5%) max load and a 16-byte mirrored tail.
  - **Java (Agrona `Int2ObjectHashMap` / `IntHashSet` / `fastutil`)**: `@flat_map.IntMap` and `@flat_map.IntSet` specialize `Int32` keys in a flat unboxed `FixedArray[Int32]` with inline single-multiply 32-bit mixing and direct integer equality — zero `Hash`/`Eq` trait dispatch and zero key boxing. `IntSet` omits the value buffer entirely (`5` bytes/slot) and accepts the full `Int32` range including `0` and `-2147483648`.
  - **C++23 (`std::flat_map`) / `boost::container::flat_map`**: `@flat_map.SortedFlatMap` stores keys and values in two parallel contiguous arrays (`keys_arr`, `vals_arr`) with `O(n)` `from_sorted_array`, `O(log n)` `lower_bound` / `upper_bound`, and cache-line `range` / `range_into`.
  - **OCaml (Jane Street `Core`) / Rust (`extract_if`) / Go (`append_to`, `drain_into`, `range_into`)**: Unified single-probe `change`, `get_or_init`, `retain`, `extract_if`, zero-allocation `each`, and caller-buffer `append_to` / `drain_into`.
- **Rejected alternatives**:
  - **`FixedArray[K?]` / `FixedArray[V?]` backing arrays**: Replaced with `UninitializedArray[K]` / `UninitializedArray[V]` since `ctrl` already tracks slot occupancy, removing `Option` boxing, redundant `is Some` checks, and `O(cap)` `None`-fill loops.
  - **64-bit internal table hashing**: Pure single-multiply 32-bit mixing (`(h ^ (h >> 16)) * 0x45D9F3BU` followed by `^ (m >> 16)`) avoids `UInt64` emulation overhead on `js` while mixing high and low bits into both `H1` and `H2`.

## 2. MoonBit Data Layout & Multi-Backend Probing Architecture

- **Zero-`Option` SoA backing storage & cached `mask`**: `FlatHashMap` stores `ctrl : FixedArray[Byte]`, `keys_buf : UninitializedArray[K]`, `vals_buf : UninitializedArray[V]`, and a precomputed `mask = cap - 1`; `IntMap` stores `ctrl : FixedArray[Byte]`, `keys_buf : FixedArray[Int32]`, `vals_buf : UninitializedArray[V]`, and `mask`; `IntSet` stores `ctrl : FixedArray[Byte]`, `keys_buf : FixedArray[Int32]`, and `mask` (`5` bytes/slot, zero value array). `clear()` and `shrink_to_fit()` allocate fresh `UninitializedArray` buffers on generic maps to release cleared references immediately.
- **Target-specialized probing (same `ctrl` layout, optimal per-target algorithm)**:
  - **`wasm` & `native` (`flat_map/group_simd.mbt`)**: Combines a **1-load home-slot hit fast path** (`ctrl[pos0] == tag && keys[pos0] == key`, resolving uncollided hits without `V128` setup) with 16-byte `V128` SIMD SwissTable quadratic triangular group probing on collisions, lazy `CTRL_EMPTY` splatting on misses, and Abseil `was_never_full` erasure.
  - **`wasm-gc` & `js` (`flat_map/group_scalar.mbt`)**: Without hardware 16-byte SIMD, constructing two 16-bit masks per group costs 32 byte loads even on an immediate hit or empty bucket. Instead, non-SIMD targets run **fused H2-tagged linear probing** directly over `ctrl`: an immediate hit or miss inspects **1 control byte**, hash collisions reject `127/128` wrong keys via the 7-bit H2 tag before touching `keys_buf`, and erasure resets `idx` to `CTRL_EMPTY` when `ctrl[(idx + 1) & mask] == CTRL_EMPTY` (otherwise `CTRL_DELETED`), preserving the invariant that no `CTRL_EMPTY` appears between a live key's home bucket and its stored slot.
  - **Single-probe insert preparation, Abseil `H1`/`H2` bit separation, & strided-key-resistant `IntSet` hashing**: `FlatHashMap::find_or_prepare_insert` and shared `find_or_prepare_int_insert` (used by both `IntMap` and `IntSet`, modeled on Abseil `find_or_prepare_insert` and Rust `hashbrown`) return `idx >= 0` on existing key hits or `-(avail + 1)` for the first `EMPTY`/`DELETED` slot encountered during the same probe, eliminating the second table probe on `set`, `get_or_init`, `change`, `FlatHashSet::insert`, and `IntSet::insert`. Following Abseil/hashbrown, `h1_index` uses the low hash bits (`h & mask`) while `h2_tag` uses the independent top 7 bits (`h >> 25`), preventing correlated H1/H2 collisions. Mutation callbacks (`get_or_init`, `change`) track structural version counters so re-entrant callback mutations trigger a safe re-probe instead of writing to stale slots; `SortedFlatMap::retain` and `SortedFlatMap::extract_if` restore contiguous ordering via `errdefer` if a predicate raises. `IntSet` mixes keys via a single-multiply Murmur3 finalizer step (`(x ^ (x >> 16)) * 0x85EBCA6BU` followed by `^ (m >> 13)`), avoiding strided-integer clustering (e.g. `i * 17` or `i * 1024`) while staying in 32-bit registers across the 4 targets. `IntSet::union`, `IntSet::intersection`, and `IntSet::difference` reuse each element's hash via `insert_unique_hashed` (skipping redundant duplicate-key lookups) and defer output allocation on `intersection`/`difference` until the first match with a capped capacity hint (zero allocation on disjoint sets, zero incremental rehashes on mid-sized overlaps).
  - **Formally verified `SortedFlatMap` binary search**: `SortedFlatMap` stores parallel flat `FixedArray` buffers (`keys_arr`, `vals_arr`) with `sorted_lower_bound`, `sorted_upper_bound`, and `sorted_search` directly proved by Why3/Z3 over `FixedArray[K]` (`K : Compare`), using direct `<` / `<=` comparisons and `keys.unsafe_get(mid)` whose bounds safety is machine-checked.

## 3. Invariants, Differential Tests & Formal Verification

- **Colocated Why3/Z3 formal verification (`flat_map/flat_map_common.mbt`, `flat_map/sorted_flat_map.mbt` + `flat_map/proof.mbtp`, `proof_enabled = true`, 10 proved goals)**:
  - `max_load_for` & `lemma swiss_empty_slot_exists` (called directly by `FlatHashMap`, `IntMap`, and `IntSet`): Z3 proves `0 < max_load < cap` and `max_load == cap - cap / 8` for `cap >= 16`, guaranteeing at least one `CTRL_EMPTY` slot so open-addressing probe loops terminate.
  - `swiss_reserve_target`, `swiss_next_growth_cap`, & iterative `next_pow2_cap` (called directly by table initialization, growth, and `reserve`): Z3 proves overflow-safe target sizing, exact power-of-two output (`swiss_is_pow2(res)`), and `7/8` load accommodation for `min_entries`.
  - `max_cap` & `sorted_grow_cap` (called directly by `FlatHashMap`, `IntMap`, `IntSet`, `FlatHashSet`, and `SortedFlatMap`): Z3 proves `res >= 0`, `res >= entries_len`, `res >= capacity`, and overflow-safe growth.
  - `sorted_lower_bound`, `sorted_upper_bound`, and `sorted_search` (called directly by `SortedFlatMap` for arbitrary `K : Compare`): Z3 proves loop termination, `unsafe_get` bounds safety, and exact ordering/hit/miss postconditions.
- **Differential & collision tests**: `FlatHashMap`, `IntMap`, and `IntSet` run randomized differential tests against reference `core` containers plus deterministic `H1`/`H2` collision whitebox tests covering multi-group probing, tombstone churn, and same-capacity tombstone compaction (`flat_map/flat_map_wbtest.mbt`, `flat_map/int_map_wbtest.mbt`, `flat_map/int_set_wbtest.mbt`), with 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc2+ca74ebe6d`, `moon bench -p ihb2032/tervyx/flat_map --target all --release`.

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_int_map_insert_1000` | `20.89 µs` | `7.56 µs` | `11.91 µs` | `7.35 µs` |
| `bench_int_map_hit_1000` | `12.19 µs` | `2.66 µs` | `3.68 µs` | `2.72 µs` |
| `bench_int_map_miss_1000` | `7.57 µs` | `5.52 µs` | `8.24 µs` | `2.85 µs` |
| `bench_flat_hash_map_insert_1000` | `15.64 µs` | `9.39 µs` | `17.07 µs` | `6.89 µs` |
| `bench_core_hashmap_insert_1000` | `31.29 µs` | `8.02 µs` | `12.29 µs` | `9.87 µs` |
| `bench_flat_hash_map_hit_1000` | `8.86 µs` | `4.37 µs` | `4.70 µs` | `3.02 µs` |
| `bench_core_hashmap_hit_1000` | `7.45 µs` | `3.72 µs` | `4.73 µs` | `2.57 µs` |
| `bench_flat_hash_map_miss_1000` | `8.40 µs` | `7.38 µs` | `4.40 µs` | `3.68 µs` |
| `bench_core_hashmap_miss_1000` | `9.15 µs` | `3.04 µs` | `3.36 µs` | `2.61 µs` |
| `bench_int_set_insert_1000` | `12.33 µs` | `6.41 µs` | `9.35 µs` | `6.71 µs` |
| `bench_core_set_insert_1000` | `49.17 µs` | `9.39 µs` | `16.65 µs` | `16.32 µs` |
| `bench_int_set_contains_hit_1000` | `7.64 µs` | `2.66 µs` | `2.22 µs` | `3.33 µs` |
| `bench_core_set_contains_hit_1000` | `7.56 µs` | `4.86 µs` | `5.42 µs` | `2.95 µs` |
| `bench_int_set_contains_miss_1000` | `6.89 µs` | `3.27 µs` | `3.02 µs` | `3.71 µs` |
| `bench_core_set_contains_miss_1000` | `11.75 µs` | `4.83 µs` | `3.62 µs` | `2.91 µs` |
| `bench_int_set_intersection_500` | `6.79 µs` | `4.61 µs` | `10.87 µs` | `4.59 µs` |
| `bench_core_set_intersection_500` | `41.13 µs` | `14.42 µs` | `24.50 µs` | `17.19 µs` |
| `bench_sorted_flat_map_get_128` | `1.19 µs` | `743.65 ns` | `1.26 µs` | `747.27 ns` |
| `bench_core_sorted_map_get_128` | `1.84 µs` | `626.25 ns` | `924.21 ns` | `910.81 ns` |

### Takeaways & Guidance

- **`IntSet` vs built-in `Set[Int32]`**: Unboxed `FixedArray[Int32]` storage (`5` bytes/slot) with single-multiply Murmur3 finalizer mixing and single-hash set algebra beats built-in `Set[Int32]` across the 4 targets on **`1000`-key insert** (`wasm` **3.99×**, `native` **2.43×**, `js` **1.78×**, `wasm-gc` **1.46×**) and **`500`-overlap `intersection`** (`wasm` **6.06×**, `native` **3.75×**, `wasm-gc` **3.13×**, `js` **2.25×**), while leading **`1000`-key hit** on `js` (**2.44×**, `2.22 µs`) and `wasm-gc` (**1.83×**, `2.66 µs`) and **`1000`-key miss** on `wasm` (**1.71×**), `wasm-gc` (**1.48×**), and `js` (**1.20×**). Use `IntSet` for `Int32` ID sets and fast integer set algebra.
- **`IntMap` vs `FlatHashMap`**: Removing generic `Hash`/`Eq` dispatch makes `IntMap` faster than `FlatHashMap` on `wasm-gc` (**1.64×** hit, **1.24×** insert), `js` (**1.28×** hit, **1.43×** insert), and `native` (**1.11×** hit). Use `IntMap` whenever keys are `Int32`.
- **Compared to `core/hashmap`**:
  - **Insert (`1000` keys)**: Single-probe `IntMap` beats `core/hashmap` across the 4 targets — **`wasm` 1.50×**, **`native` 1.34×**, **`wasm-gc` 1.06×**, **`js` 1.03×**. `FlatHashMap` beats `core/hashmap` on **`wasm` 2.00×** and **`native` 1.43×**.
  - **Hit (`1000` keys)**: `IntMap` beats `core/hashmap` on **`wasm-gc` 1.40×** (`2.66 µs` vs `3.72 µs`) and **`js` 1.29×** (`3.68 µs` vs `4.73 µs`), and stays close on **`native`** (`2.72 µs` vs `2.57 µs`).
  - **Miss (`1000` keys)**: `IntMap` beats `core/hashmap` on **`wasm` 1.21×** (`7.57 µs` vs `9.15 µs`); `FlatHashMap` beats `core/hashmap` on **`wasm` 1.09×**.
- **`SortedFlatMap`**: Beats `core/sorted_map` by **1.55×** on `wasm` (`1.19 µs` vs `1.84 µs`) and **1.22×** on `native` (`747.27 ns` vs `910.81 ns`) for 128-key ordered lookup with formally verified binary search and minimal contiguous `FixedArray` footprint; for write-heavy larger ordered maps, use `ihb2032/tervyx/btree`.
