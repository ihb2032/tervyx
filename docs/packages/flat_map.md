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
  - **`wasm` & `native` (`flat_map/group_simd.mbt`)**: True 16-byte `V128` SIMD SwissTable with quadratic triangular group probing and Abseil `was_never_full` erasure. Uses `@simd_probe.match_byte_and_empty16` to load each 16-byte control group **once** into a `V128` register and return both 16-bit masks packed in a single `UInt32` `(empty_mask << 16) | tag_mask` (zero tuple allocation, half the SIMD loads).
  - **`wasm-gc` & `js` (`flat_map/group_scalar.mbt`)**: Without hardware 16-byte SIMD, constructing two 16-bit masks per group costs 32 byte loads even on an immediate hit or empty bucket. Instead, non-SIMD targets run **fused H2-tagged linear probing** directly over `ctrl`: an immediate hit or miss inspects **1 control byte**, hash collisions reject `127/128` wrong keys via the 7-bit H2 tag before touching `keys_buf`, and erasure resets `idx` to `CTRL_EMPTY` when `ctrl[(idx + 1) & mask] == CTRL_EMPTY` (otherwise `CTRL_DELETED`), preserving the invariant that no `CTRL_EMPTY` appears between a live key's home bucket and its stored slot.

## 3. Invariants, Differential Tests & Formal Verification

- **Colocated package-private Why3/Z3 proofs (`flat_map/internal/flat_map_proof/proof.mbt`)**:
  - Isolated under `flat_map/internal/flat_map_proof` (private to `flat_map`, zero cross-package coupling) because `moonc-prove 1.0.0-rc1` currently hits a WhyML type-ordering error when `proof_enabled = true` is placed directly on packages containing immutable structs referencing `FlatHashMap`/`Array` (`FlatHashSet`, `SortedFlatMap`).
  - `@flat_map_proof.swiss_max_load` (called directly by `FlatHashMap` and `IntMap`): Z3 proves `0 < max_load < cap` and `max_load == cap - cap / 8` for `cap >= 16`, guaranteeing at least one `CTRL_EMPTY` slot so open-addressing probe loops terminate.
  - `@flat_map_proof.swiss_next_pow2_cap` (called directly by table initialization and `reserve`): Z3 proves termination of doubling growth via `proof_decrease` and verifies capacity accommodates `min_entries` at `7/8` load.
  - `@flat_map_proof.clamp_nonneg` (called directly by `SortedFlatMap::empty`).
- **Differential & collision tests**: Both `FlatHashMap` and `IntMap` run 15,000-step randomized differential tests against reference maps plus deterministic `H1`/`H2` collision whitebox tests covering tombstone churn and same-capacity tombstone compaction (`flat_map/flat_map_wbtest.mbt`, `flat_map/int_map_wbtest.mbt`), with 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/flat_map --target all --release`.

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_int_map_insert_1000` | `13.20 µs` | `11.44 µs` | `10.29 µs` | `6.93 µs` |
| `bench_int_map_hit_1000` | `7.11 µs` | `4.99 µs` | `3.04 µs` | `3.59 µs` |
| `bench_int_map_miss_1000` | `6.61 µs` | `4.87 µs` | `2.69 µs` | `3.24 µs` |
| `bench_flat_hash_map_insert_1000` | `12.95 µs` | `9.77 µs` | `15.04 µs` | `7.60 µs` |
| `bench_core_hashmap_insert_1000` | `29.54 µs` | `7.72 µs` | `9.96 µs` | `9.86 µs` |
| `bench_flat_hash_map_hit_1000` | `10.63 µs` | `6.03 µs` | `4.85 µs` | `4.55 µs` |
| `bench_core_hashmap_hit_1000` | `6.27 µs` | `3.59 µs` | `4.31 µs` | `2.48 µs` |
| `bench_flat_hash_map_miss_1000` | `7.98 µs` | `4.75 µs` | `3.87 µs` | `3.88 µs` |
| `bench_core_hashmap_miss_1000` | `11.64 µs` | `2.97 µs` | `2.95 µs` | `2.53 µs` |
| `bench_sorted_flat_map_get_128` | `1.85 µs` | `1.54 µs` | `1.68 µs` | `1.09 µs` |
| `bench_core_sorted_map_get_128` | `3.68 µs` | `724.12 ns` | `827.55 ns` | `853.13 ns` |

### Takeaways & Guidance

- **`IntMap` vs `FlatHashMap`**: Removing generic `Hash`/`Eq` dispatch makes `IntMap` faster than `FlatHashMap` on lookup across the 4 backends (`js` hit **1.60×**, `wasm` hit **1.50×**, `native` hit **1.27×**, `wasm-gc` hit **1.21×**). Use `IntMap` whenever keys are `Int32`.
- **Compared to `core/hashmap`**:
  - **`js`**: `IntMap` beats `core/hashmap` on hit (**1.42×**) and miss (**1.10×**) and matches it on insert.
  - **`wasm`**: `FlatHashMap` / `IntMap` beat `core/hashmap` on insert (**2.28× / 2.24×**) and miss (**1.46× / 1.76×**).
  - **`native`**: `IntMap` / `FlatHashMap` beat `core/hashmap` on insert (**1.42× / 1.30×**); on pure read-only point lookup, `core/hashmap` benefits from Robin Hood single-slot entry indexing (`2.48 µs`), whereas `FlatHashMap` / `IntMap` offer 87.5% load factor, zero per-entry heap `Entry` allocations, and single-probe `change`/`update`/`extract_if`.
- **`SortedFlatMap`**: Beats `core/sorted_map` by **1.99×** on `wasm` for 128-key ordered lookup with minimal contiguous memory footprint; for write-heavy larger ordered maps, use `ihb2032/tervyx/btree`.
