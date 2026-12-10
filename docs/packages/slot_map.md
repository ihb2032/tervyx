# `ihb2032/tervyx/slot_map` — Generational Arenas (`SlotMap` / `DenseSlotMap` / `SecondaryMap`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

Entity-component systems (ECS), graph/scene nodes, timer/connection handle
tables, and self-referential arenas need **`O(1)` lookup/insert/remove + compact
stable handles + ABA protection when slots are recycled + cache-friendly
iteration**. A `Map[Int32, T]` with monotonic IDs pays hashing and probing on
each lookup, while raw array indices suffer silent ABA aliasing on reuse.
`ihb2032/tervyx/slot_map` provides a complete generational arena family:

- **Cross-language design influences**:
  - **Rust (`slotmap` crate)**:
    - `@slot_map.Key`: `#valtype` immutable value handle (`idx : UInt32`, `ver : UInt32`) with zero heap boxing and derived `Eq`, `Compare`, `Hash`, and `@debug.Debug`.
    - `@slot_map.SlotMap`: Flat `FixedArray` SoA slot storage with intrusive free list (`free_head`) and exception-safe `insert_with_key` (`errdefer` rolls back the reserved slot if the constructor closure raises) for self-referential objects.
    - `@slot_map.DenseSlotMap`: Packs live keys and values into contiguous `keys_arr` / `vals_arr` arrays with `swap-remove`, eliminating hole scanning under heavy fragmentation.
    - `@slot_map.SecondaryMap`: SoA auxiliary property map keyed by `Key` handles minted by a primary `SlotMap` or `DenseSlotMap`, independently checking generational versions and rejecting stale keys on `SecondaryMap::set` (`cur_ver > key.ver`).
  - **OCaml (`update`) / Rust (`retain`, `extract_if`) / Go (`append_to`, `drain_into`)**: Unified across the 3 arena types alongside `each` and `to_array` (see [api_conventions.md](../api_conventions.md)).
- **Rejected alternatives**:
  - **Per-slot heap `Slot[T]` structs with `Option[T]`**: Replaced by flat Structure-of-Arrays (SoA) buffers + `UninitializedArray[T]`, removing both per-slot heap object indirection and redundant `Option` tagging.

## 2. MoonBit Data Layout & Multi-Backend Tradeoffs

- **Flat `FixedArray` SoA + `UninitializedArray[T]` (zero per-slot heap structs, zero `Array` wrapper indirection on `SlotMap`, zero `Option` wrapping)**:
  - `SlotMap[T]` stores flat `vers : FixedArray[UInt32]`, `next_free : FixedArray[Int32]`, `vals : UninitializedArray[T]`, and a direct `slot_len : Int32` field (unified single growth check on insert, removing `Array` header indirection on every `get`, `set`, `remove`, and iterator step).
  - `DenseSlotMap[T]` stores `vers : Array[UInt32]`, `pos_or_next : Array[Int32]`, `keys_arr : Array[Key]`, and `vals_arr : Array[T]`.
  - `SecondaryMap[T]` stores `vers : Array[UInt32]` and `vals : UninitializedArray[T]`.
  - On `clear()` and `drain_into()`, `SlotMap` and `SecondaryMap` replace `vals` with a fresh `UninitializedArray::make(...)` so cleared objects become immediately GC-eligible.
- **Odd/even generation encoding & direct bounds checks**: Live slots hold odd non-zero versions (`1U, 3U, 5U, ...`), free slots hold even versions, and `Key::null()` uses `ver == 0U`. `SlotMap::alloc_slot` returns `#valtype Key` directly (zero `(Int32, UInt32)` tuple allocation on insert), and `SlotMap` validates `idx >= 0 && idx < self.slot_len` directly against the `slot_len` field before unchecked indexing. Iterators (`values`, `keys`, `iter`) hoist backing references and use dedicated loops so `SecondaryMap::keys` / `SecondaryMap::values` avoid `(Key, T)` tuple allocation.
- **`SlotMap` vs `DenseSlotMap`**:
  - Prefer `SlotMap` for lowest point-lookup latency (`get`/`set`/`update`) when fragmentation is modest.
  - Prefer `DenseSlotMap` when iteration over heavily fragmented tables dominates.

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`slot_map/key.mbt`, `slot_map/slot_map.mbt` + `slot_map/proof.mbtp`, `proof_enabled = true`, 8 proved goals)**:
  - `Key::null`, `Key::is_null`, `Key::version`: Public method contracts proved directly by Z3, establishing sentinel nullness (`ver == 0U && idx == 0U`) and version observation semantics.
  - `clamp_nonneg` & `slot_grow_cap`: Z3 proves negative capacities clamp safely to `0` and slot growth stays strictly within `[8, 2^29]` without signed 32-bit overflow.
  - `next_live_ver`, `next_free_ver`, & `lemma live_ver_nonzero`: Z3 proves odd/even generational version transitions preserve parity (`ver_is_live` / `ver_is_free`) and never wrap a live version onto sentinel `0U`.
  - Scope note: `SlotMap`, `DenseSlotMap`, and `SecondaryMap` contain `mut` fields (outside `moonc-prove 1.0.0-rc2` support); full generational lifecycle, ABA rejection, `DenseSlotMap` swap-remove, and `SecondaryMap` synchronization are covered by randomized differential tests with 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc2+ca74ebe6d`, `moon bench -p ihb2032/tervyx/slot_map --target all --release`.

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_slot_map_lookup_1000` | `2.23 µs` | `1.62 µs` | `3.00 µs` | `779.81 ns` |
| `bench_core_map_int_lookup_1000` | `6.74 µs` | `3.79 µs` | `4.77 µs` | `2.50 µs` |
| `bench_dense_slot_map_iter_fragmented_1000` | `2.10 µs` | `2.02 µs` | `1.50 µs` | `865.44 ns` |
| `bench_slot_map_iter_fragmented_1000` | `3.35 µs` | `2.07 µs` | `2.51 µs` | `1.22 µs` |
| `bench_core_map_iter_fragmented_1000` | `14.77 µs` | `2.74 µs` | `3.14 µs` | `4.12 µs` |

### Takeaways & Guidance

- **1000 random lookups**: Flat `FixedArray` `SlotMap` outperforms `core/Map[Int32, V]` across the 4 backends — **`native` 3.21×** (`779.81 ns`, `0.78 ns`/lookup), **`wasm` 3.02×**, **`wasm-gc` 2.34×**, **`js` 1.59×**.
- **Fragmented iteration (50% deleted)**: `DenseSlotMap` is fastest across the 4 backends — **`wasm` 7.03×**, **`native` 4.76×**, **`js` 2.09×**, **`wasm-gc` 1.36×** vs `core/Map`; flat `FixedArray` `SlotMap` iteration also beats `core/Map` across the 4 targets (**`wasm` 4.41×**, **`native` 3.38×**, **`wasm-gc` 1.32×**, **`js` 1.25×**).
