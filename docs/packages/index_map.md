# `ihb2032/tervyx/index_map` — Insertion-Ordered Indexed Hash Collections (`IndexMap`, `IndexSet`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

When workloads need `O(1)` hash lookups **and** deterministic insertion order,
`O(1)` dense random index access (`get_index(i)`), fast contiguous iteration, or
in-place sorting (`sort_keys` / `sort` / `sort_by`), linked-list ordered maps
and sets chase heap pointers on iteration and cannot index by integer position.
`ihb2032/tervyx/index_map` provides `@index_map.IndexMap[K, V]` and
`@index_map.IndexSet[K]`:

- **Cross-language design influences**:
  - **Rust `indexmap` / Python 3.7+ `dict` / Zig `std.ArrayHashMap`**:
    separates dense contiguous `SoA` entry arrays (`keys_buf`, `vals_buf`,
    `hashes_buf` for `0..<len`) from a sparse hash index storing dense indices.
    Iteration scans contiguous memory without linked-list pointers or empty
    buckets, and `get_index` / `set_index` / `first` / `last` / `pop` run in
    `O(1)` time.
  - **C++ Abseil SwissTable**: 7-bit `H2` control bytes (`ctrl`) with `7/8`
    max load and a 16-byte mirrored tail on SIMD targets.
  - **Explicit deletion semantics (Rust `indexmap` 2.0)**: `swap_remove` /
    `swap_remove_index` run in `O(1)` time by moving the last dense entry into
    the vacated slot, while `shift_remove` / `shift_remove_index` run in `O(n)`
    time preserving relative insertion order (ambiguous `remove` is omitted so
    callers choose order semantics explicitly).
  - **Cached-hash set algebra (`IndexSet`)**: `union`, `intersection`,
    `difference`, `is_subset`, `is_disjoint`, and `Eq` scan dense `keys_buf` +
    `hashes_buf` directly, probing the peer sparse table with precomputed
    32-bit hashes without re-hashing `K` or allocating iterator closures (requiring
    `K : Eq` without `K : Hash`).
  - **OCaml Jane Street `Core`** (`change`) and **Go `Append`**
    (`append_to`, `drain_into`).
- **Tradeoffs**:
  - Lookup pays one extra `Int32` indirection (`indices[bucket] -> dense_idx`)
    compared to unordered `@flat_map.FlatHashMap` / `@flat_map.FlatHashSet`, in
    exchange for deterministic order, `O(1)` integer indexing, `O(1)` `pop` /
    `swap_remove`, stable `sort_keys` / `sort` / `sort_by`, cached-hash set
    algebra, and contiguous flat-array iteration (`each` beats `core/Map` and
    `core/Set` across the 4 targets, up to **4.22×** on `wasm-gc`).

## 2. MoonBit Data Layout & Multi-Backend Optimization

- **Zero-`Option` Dense SoA + Sparse SwissTable (`index_map/index_map.mbt`, `index_map/index_set.mbt`)**:
  - Dense arrays (`keys_buf : UninitializedArray[K]`, `vals_buf : UninitializedArray[V]`,
    `hashes_buf : FixedArray[UInt32]`) eliminate `Option` boxing and cache each
    entry's 32-bit hash so `rehash_sparse`, `swap_remove`, `sort_keys`, `sort`,
    `sort_by`, `retain`, `extract_if`, set algebra, and `Eq` operate without
    re-hashing `K`.
  - Sparse arrays (`ctrl : FixedArray[Byte]`, `indices : FixedArray[Int32]`)
    maintain `7/8` load (`index_max_load`), guaranteeing at least one
    `CTRL_EMPTY` slot in non-empty tables. `clear()` resets tombstone state even
    when `len == 0` and reallocates `keys_buf`/`vals_buf` to release GC
    references; `IndexMap::change` tracks a structural version counter against
    re-entrant callback mutations; `retain` and `extract_if` restore dense
    compaction and rebuild sparse indices via `errdefer` if a predicate raises;
    and `Default for IndexMap[K, V]` requires no `Eq + Hash` bounds.
- **Target-specialized probing**:
  - **`wasm` & `native` (`index_map/group_simd.mbt`)**: 1-load home-bucket hit
    fast path (`ctrl[pos0] == tag`) falling back to 16-byte `V128` SIMD group
    probing (`@simd_probe.load_fixed16` / `match_eq_mask` / `high_bit_mask`),
    Abseil two-window `can_erase_to_empty`, and SIMD `find_bucket_by_dense_idx`
    (zero `K::equal` calls on `swap_remove` and `pop`).
  - **`wasm-gc` & `js` (`index_map/group_scalar.mbt`)**: fused H2-tagged scalar
    linear probing rejecting `127/128` hash collisions via the 7-bit H2 byte
    before touching `indices` or `keys_buf`, avoiding 32-load software SIMD
    emulation overhead.
- **`ever_erased`-guarded home-bucket empty-slot fast path**:
  - Tracks whether any sparse slot was erased since the latest fresh/rebuilt
    table. When `!ever_erased`, an `EMPTY` home bucket in `set` or `get`
    immediately guarantees key absence across both 16-byte SIMD SwissTable and
    scalar linear probing, avoiding probe-helper calls during bulk table
    construction (accelerating `bench_index_map_insert_1000` to **`5.52 µs`**
    on `native` and **`7.23 µs`** on `wasm`).

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`index_map/index_common.mbt` + `index_map/proof.mbtp`, `proof_enabled = true`, 7 proved goals)**:
  - `index_max_load` & `lemma index_empty_slot_exists`: proves `0 < max_load < cap`
    and `max_load == cap - cap / 8` for `16 <= cap <= 2^29`, ensuring at least
    one `CTRL_EMPTY` slot so open-addressing probes terminate.
  - `index_reserve_target`, `index_next_bucket_cap`, & iterative
    `index_next_pow2_cap`: proves overflow-safe target sizing, exact
    power-of-two output (`index_is_pow2(res)`), and `7/8` load coverage for
    `min_entries`.
  - `index_dense_next_cap`: proves dense SoA capacity growth satisfies
    `res >= max(8, cur_cap, min_needed)` and `res <= 2^27`.
  - `lemma index_swap_back_valid`: proves `0 <= idx <= last == len - 1 < len`
    for `O(1)` `swap_remove` tail relocation with zero runtime wrapper overhead.
  - Scope note: `IndexMap` and `IndexSet` contain `mut` fields, which
    `moonc-prove 1.0.0-rc1` (`[4207]`) does not yet allow inside contracted
    methods. End-to-end ordering, 10,000-step `IndexMap` + 5,000-step `IndexSet`
    differential fuzzing against ordered reference arrays, multi-group hash
    collisions, tombstone compaction, and sparse-to-dense bijection invariants
    are verified by unit tests with 100% line coverage across the 4 targets.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/index_map --target all --release`.

### `IndexMap[Int32, Int32]` vs `core/Map[Int32, Int32]` (1,000 entries)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_index_map_insert_1000` | `7.23 µs` | `8.71 µs` | `15.90 µs` | `5.52 µs` |
| `bench_core_map_insert_1000` | `38.24 µs` | `8.90 µs` | `17.40 µs` | `15.20 µs` |
| `bench_index_map_hit_1000` | `10.56 µs` | `4.62 µs` | `6.16 µs` | `3.17 µs` |
| `bench_core_map_hit_1000` | `5.81 µs` | `3.09 µs` | `5.78 µs` | `2.97 µs` |
| `bench_index_map_each_1000` | `1.62 µs` | `537.48 ns` | `1.57 µs` | `1.35 µs` |
| `bench_core_map_each_1000` | `2.09 µs` | `2.27 µs` | `2.95 µs` | `1.38 µs` |
| `bench_index_map_iter_1000` | `28.37 µs` | `4.51 µs` | `6.08 µs` | `6.81 µs` |
| `bench_core_map_iter_1000` | `33.09 µs` | `5.64 µs` | `5.55 µs` | `7.48 µs` |
| `bench_index_map_get_index_1000` | `24.76 µs` | `2.57 µs` | `4.19 µs` | `5.04 µs` |
| `bench_index_map_swap_remove_500` | `16.96 µs` | `13.69 µs` | `26.94 µs` | `9.30 µs` |
| `bench_core_map_remove_500` | `54.29 µs` | `14.88 µs` | `29.17 µs` | `21.38 µs` |

### `IndexSet[Int32]` vs built-in `Set[Int32]` (1,000 / 500 elements)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_index_set_insert_1000` | `8.89 µs` | `8.14 µs` | `15.16 µs` | `6.30 µs` |
| `bench_core_set_insert_1000` | `41.49 µs` | `9.09 µs` | `12.22 µs` | `14.51 µs` |
| `bench_index_set_each_1000` | `1.42 µs` | `447.71 ns` | `963.88 ns` | `1.14 µs` |
| `bench_core_set_each_1000` | `1.76 µs` | `1.72 µs` | `2.96 µs` | `1.45 µs` |
| `bench_index_set_intersection_500` | `3.88 µs` | `2.67 µs` | `7.67 µs` | `2.58 µs` |
| `bench_core_set_intersection_500` | `16.24 µs` | `5.96 µs` | `9.68 µs` | `7.25 µs` |
| `bench_index_set_swap_remove_500` | `17.68 µs` | `14.20 µs` | `28.00 µs` | `9.57 µs` |
| `bench_core_set_remove_500` | `52.38 µs` | `16.30 µs` | `24.50 µs` | `18.99 µs` |

### Takeaways & Guidance

- **Cached-hash set algebra (`IndexSet::intersection`, 500 elements)**: Scanning dense
  `keys_buf` + `hashes_buf` without re-hashing beats built-in `Set::intersection`
  across the 4 targets (**4.19×** on `wasm`, **2.81×** on `native`, **2.23×**
  on `wasm-gc`, **1.26×** on `js`).
- **Dense iteration (`each_1000`)**: Both `IndexMap::each` (**1.02×–4.22×**)
  and `IndexSet::each` (**1.24×–3.84×**, down to `447.71 ns` on `wasm-gc` and
  `963.88 ns` on `js`) beat built-in `Map` / `Set` across the 4 targets.
- **Bulk construction & `O(1)` `swap_remove`**: `IndexMap` beats `core/Map`
  across the 4 targets on both `insert_1000` (**1.02×–5.29×**) and
  `swap_remove_500` (**1.08×–3.20×**); `IndexSet` beats built-in `Set` on
  `wasm` (**4.67×** insert, **2.96×** remove), `native` (**2.30×** insert,
  **1.98×** remove), and `wasm-gc` (**1.12×** insert, **1.15×** remove).
