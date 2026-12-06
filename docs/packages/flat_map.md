# `ihb2032/tervyx/flat_map` — SwissTable Maps, Unboxed `IntMap` & `SortedFlatMap`

## 1. Purpose, Cross-Language Selection & Tradeoffs

Symbol tables, request caches, integer-ID registries, and read-heavy small
ordered maps benefit strongly from flat contiguous memory layouts.
`ihb2032/tervyx/flat_map` provides 4 flat-array containers conforming to the
unified Map & Set vocabulary ([api_conventions.md](../api_conventions.md)):

- **Cross-language design influences**:
  - **C++ (Abseil `flat_hash_map` / Folly `F14`) & Rust (`hashbrown`)**: `@flat_map.FlatHashMap` and `@flat_map.FlatHashSet` use open-addressed SwissTable metadata (`ctrl : FixedArray[Byte]` storing `CTRL_EMPTY = 0x80`, `CTRL_DELETED = 0xFE`, or 7-bit `H2` fingerprints) with `7/8` (87.5%) max load and a 16-byte mirrored tail.
  - **Java (Agrona `Int2ObjectHashMap` / `fastutil`)**: `@flat_map.IntMap` specializes `Int32` keys in a flat unboxed `FixedArray[Int32]` with inline 32-bit `fmix32` hashing and direct integer equality — zero `Hash`/`Eq` trait dispatch and zero key boxing.
  - **C++23 (`std::flat_map`) / `boost::container::flat_map`**: `@flat_map.SortedFlatMap` stores keys and values in two parallel contiguous arrays (`keys_arr`, `vals_arr`) with `O(n)` `from_sorted_array`, `O(log n)` `lower_bound` / `upper_bound`, and cache-line `range` / `range_into`.
  - **OCaml (Jane Street `Core`) / Rust (`extract_if`) / Go (`append_to`, `range_into`)**: Unified single-probe `change`, `update`, `get_or_init`, `retain`, `extract_if`, and caller-buffer `append_to`.
- **Rejected alternatives**:
  - **`FixedArray[K?]` / `FixedArray[V?]` backing arrays**: Replaced with `UninitializedArray[K]` / `UninitializedArray[V]` since `ctrl` already tracks slot occupancy, removing `Option` boxing, redundant `is Some` checks, and `O(cap)` `None`-fill loops.
  - **64-bit internal table hashing**: Pure 32-bit `fmix32` avoids `UInt64` emulation overhead on `js`.

## 2. MoonBit Data Layout & Multi-Backend Probing Architecture

- **Zero-`Option` SoA backing storage**: `FlatHashMap` stores `ctrl : FixedArray[Byte]`, `keys_buf : UninitializedArray[K]`, and `vals_buf : UninitializedArray[V]`; `IntMap` stores `ctrl : FixedArray[Byte]`, `keys_buf : FixedArray[Int32]`, and `vals_buf : UninitializedArray[V]`. `clear()` and `shrink_to_fit()` allocate fresh `UninitializedArray` buffers to release cleared references immediately.
- **Target-specialized probing (same `ctrl` layout, optimal per-target algorithm)**:
  - **`wasm` & `native` (`flat_map/group_simd.mbt`)**: True 16-byte `V128` SIMD SwissTable with quadratic triangular group probing and Abseil `was_never_full` erasure. Each probe hoists `v_tag` and `v_empty` outside the loop, loads each 16-byte control group once into a `V128` register via `@simd_probe.load_fixed16`, checks `@simd_probe.match_eq_mask(g, v_tag)` first (skipping the empty-mask check on hits), and computes `@simd_probe.match_eq_mask(g, v_empty)` lazily on misses.
  - **`wasm-gc` & `js` (`flat_map/group_scalar.mbt`)**: Without hardware 16-byte SIMD, constructing two 16-bit masks per group costs 32 byte loads even on an immediate hit or empty bucket. Instead, non-SIMD targets run **fused H2-tagged linear probing** directly over `ctrl`: an immediate hit or miss inspects **1 control byte**, hash collisions reject `127/128` wrong keys via the 7-bit H2 tag before touching `keys_buf`, and erasure resets `idx` to `CTRL_EMPTY` when `ctrl[(idx + 1) & mask] == CTRL_EMPTY` (otherwise `CTRL_DELETED`), preserving the invariant that no `CTRL_EMPTY` appears between a live key's home bucket and its stored slot.
  - **Single-probe insert preparation across the 4 targets**: `FlatHashMap::find_or_prepare_insert` and `IntMap::find_or_prepare_insert` (modeled on Abseil `find_or_prepare_insert` and Rust `hashbrown`) return `idx >= 0` on existing key hits or `-(avail + 1)` for the first `EMPTY`/`DELETED` slot encountered during the same probe, eliminating the second table probe on `set`, `get_or_init`, `change`, and `FlatHashSet::insert`.
  - **Formally verified `SortedFlatMap` binary search**: `SortedFlatMap` stores parallel flat `FixedArray` buffers (`keys_arr`, `vals_arr`) with `sorted_lower_bound`, `sorted_upper_bound`, and `sorted_search` directly proved by Why3/Z3 over `FixedArray[K]` (`K : Compare`), using `keys.unsafe_get(mid)` whose bounds safety is machine-checked.

## 3. Invariants, Differential Tests & Formal Verification

- **Colocated Why3/Z3 formal verification (`flat_map/flat_hash_map.mbt`, `flat_map/sorted_flat_map.mbt` + `flat_map/proof.mbtp`, `proof_enabled = true`)**:
  - `max_load_for` (called directly by `FlatHashMap` and `IntMap`): Z3 proves `0 < max_load < cap` and `max_load == cap - cap / 8` for `cap >= 16`, guaranteeing at least one `CTRL_EMPTY` slot so open-addressing probe loops terminate.
  - `grow_pow2_cap` / `next_pow2_cap` (called directly by table initialization and `reserve`): Z3 proves termination of doubling growth via `proof_decrease` and verifies capacity accommodates `min_entries` at `7/8` load.
  - `max_cap` (called directly by `FlatHashMap`, `IntMap`, `FlatHashSet`, and `SortedFlatMap` constructors): Z3 proves `res >= 0`, `res >= entries_len`, and `res >= capacity`.
  - `sorted_lower_bound`, `sorted_upper_bound`, and `sorted_search` (called directly by `SortedFlatMap` for arbitrary `K : Compare`): Z3 proves loop termination, `unsafe_get` bounds safety, and exact ordering/hit/miss postconditions.
- **Differential & collision tests**: Both `FlatHashMap` and `IntMap` run 15,000-step randomized differential tests against reference maps plus deterministic `H1`/`H2` collision whitebox tests covering tombstone churn and same-capacity tombstone compaction (`flat_map/flat_map_wbtest.mbt`, `flat_map/int_map_wbtest.mbt`), with 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/flat_map --target all --release`.

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_int_map_insert_1000` | `10.01 µs` | `6.77 µs` | `9.44 µs` | `6.64 µs` |
| `bench_int_map_hit_1000` | `7.49 µs` | `4.61 µs` | `2.99 µs` | `3.37 µs` |
| `bench_int_map_miss_1000` | `6.12 µs` | `4.66 µs` | `2.62 µs` | `2.92 µs` |
| `bench_flat_hash_map_insert_1000` | `12.82 µs` | `8.63 µs` | `10.16 µs` | `6.34 µs` |
| `bench_core_hashmap_insert_1000` | `29.48 µs` | `7.66 µs` | `10.42 µs` | `8.80 µs` |
| `bench_flat_hash_map_hit_1000` | `10.38 µs` | `5.79 µs` | `4.69 µs` | `4.09 µs` |
| `bench_core_hashmap_hit_1000` | `6.29 µs` | `3.43 µs` | `4.20 µs` | `2.42 µs` |
| `bench_flat_hash_map_miss_1000` | `7.55 µs` | `6.80 µs` | `3.93 µs` | `3.74 µs` |
| `bench_core_hashmap_miss_1000` | `11.52 µs` | `2.90 µs` | `2.98 µs` | `2.48 µs` |
| `bench_sorted_flat_map_get_128` | `1.51 µs` | `1.34 µs` | `1.41 µs` | `1.04 µs` |
| `bench_core_sorted_map_get_128` | `1.89 µs` | `709.45 ns` | `807.15 ns` | `811.63 ns` |

### Takeaways & Guidance

- **`IntMap` vs `FlatHashMap`**: Removing generic `Hash`/`Eq` dispatch makes `IntMap` faster than `FlatHashMap` on lookup across the 4 backends (`js` hit **1.57×**, `wasm` hit **1.39×**, `wasm-gc` hit **1.26×**, `native` hit **1.21×**). Use `IntMap` whenever keys are `Int32`.
- **Compared to `core/hashmap`**:
  - **Insert (`1000` keys)**: Single-probe `IntMap` beats `core/hashmap` across the 4 targets — **`wasm` 2.95×**, **`native` 1.33×**, **`wasm-gc` 1.13×**, **`js` 1.10×**. `FlatHashMap` beats `core/hashmap` on **`wasm` 2.30×**, **`native` 1.39×**, and **`js` 1.03×**.
  - **`js` lookup**: `IntMap` beats `core/hashmap` on hit (**1.40×**) and miss (**1.14×**).
  - **`wasm` miss**: `IntMap` (**1.88×**) and `FlatHashMap` (**1.53×**) beat `core/hashmap`.
  - **`native` lookup**: On pure read-only point lookup, `core/hashmap` benefits from Robin Hood single-slot entry indexing (`2.42 µs`), whereas `FlatHashMap` / `IntMap` offer 87.5% load factor, zero per-entry heap `Entry` allocations, faster insertions, and single-probe `change`/`update`/`extract_if`.
- **`SortedFlatMap`**: Beats `core/sorted_map` by **1.25×** on `wasm` for 128-key ordered lookup with formally verified binary search and minimal contiguous `FixedArray` footprint; for write-heavy larger ordered maps, use `ihb2032/tervyx/btree`.
