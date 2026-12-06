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
    - `@slot_map.SlotMap`: Flat SoA slot storage with intrusive free list (`free_head`) and `insert_with_key` for self-referential objects.
    - `@slot_map.DenseSlotMap`: Packs live keys and values into contiguous `keys_arr` / `vals_arr` arrays with `swap-remove`, eliminating hole scanning under heavy fragmentation.
    - `@slot_map.SecondaryMap`: SoA auxiliary property map keyed by `Key` handles minted by a primary `SlotMap` or `DenseSlotMap`, independently checking generational versions.
  - **OCaml (`update`) / Rust (`retain`, `extract_if`) / Go (`append_to`, `drain_into`)**: Unified across the 3 arena types (see [api_conventions.md](../api_conventions.md)).
- **Rejected alternatives**:
  - **Per-slot heap `Slot[T]` structs with `Option[T]`**: Replaced by flat Structure-of-Arrays (SoA) buffers + `UninitializedArray[T]`, removing both per-slot heap object indirection and redundant `Option` tagging.

## 2. MoonBit Data Layout & Multi-Backend Tradeoffs

- **Flat SoA + `UninitializedArray[T]` (zero per-slot heap structs, zero `Option` wrapping)**:
  - `SlotMap[T]` stores `vers : Array[UInt32]`, `next_free : Array[Int32]`, and `vals : UninitializedArray[T]`.
  - `DenseSlotMap[T]` stores `vers : Array[UInt32]`, `pos_or_next : Array[Int32]`, `keys_arr : Array[Key]`, and `vals_arr : Array[T]`.
  - `SecondaryMap[T]` stores `vers : Array[UInt32]` and `vals : UninitializedArray[T]`.
  - On `clear()` and `drain_into()`, `SlotMap` and `SecondaryMap` replace `vals` with a fresh `UninitializedArray::make(...)` so cleared objects become immediately GC-eligible.
- **Odd/even generation encoding & single-comparison bounds checks**: Live slots hold odd non-zero versions (`1U, 3U, 5U, ...`), free slots hold even versions, and `Key::null()` uses `ver == 0U`. `SlotMap::alloc_slot` returns `#valtype Key` directly (zero `(Int32, UInt32)` tuple allocation on insert), and `get`/`set`/`contains`/`update`/`remove` across `SlotMap`, `DenseSlotMap`, and `SecondaryMap` combine `idx >= 0 && idx < len` into one unsigned check `key.idx < vers.length().reinterpret_as_uint()` before unchecked indexing. Iterators (`values`, `keys`, `iter`) hoist backing references and use dedicated loops so `SecondaryMap::keys` / `SecondaryMap::values` avoid `(Key, T)` tuple allocation.
- **`SlotMap` vs `DenseSlotMap`**:
  - Prefer `SlotMap` for lowest point-lookup latency (`get`/`set`/`update`) when fragmentation is modest.
  - Prefer `DenseSlotMap` when iteration over heavily fragmented tables dominates.

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`slot_map/key.mbt`, `slot_map/slot_map.mbt` + `slot_map/proof.mbtp`, `proof_enabled = true`)**:
  - `Key::null`, `Key::is_null`, `Key::version`: Public method contracts proved directly by Z3, establishing sentinel nullness (`ver == 0U && idx == 0U`) and version observation semantics.
  - `clamp_nonneg` (called directly by `SlotMap`, `DenseSlotMap`, and `SecondaryMap` constructors): Z3 proves negative capacities clamp safely to `0`.
  - Scope note: `SlotMap`, `DenseSlotMap`, and `SecondaryMap` contain `mut` fields and `Array` storage (outside `moonc-prove 1.0.0-rc1` support); full generational lifecycle, ABA rejection, `DenseSlotMap` swap-remove, and `SecondaryMap` synchronization are covered by randomized differential tests with 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/slot_map --target all --release`.

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_slot_map_lookup_1000` | `2.17 µs` | `1.56 µs` | `2.69 µs` | `812.74 ns` |
| `bench_core_map_int_lookup_1000` | `5.40 µs` | `3.52 µs` | `4.39 µs` | `2.35 µs` |
| `bench_dense_slot_map_iter_fragmented_1000` | `1.91 µs` | `1.75 µs` | `1.44 µs` | `812.03 ns` |
| `bench_slot_map_iter_fragmented_1000` | `3.12 µs` | `1.98 µs` | `2.76 µs` | `1.16 µs` |
| `bench_core_map_iter_fragmented_1000` | `13.73 µs` | `2.46 µs` | `2.83 µs` | `4.05 µs` |

### Takeaways & Guidance

- **1000 random lookups**: `SlotMap` outperforms `core/Map[Int32, V]` across the 4 backends — **`native` 2.89×**, **`wasm` 2.49×**, **`wasm-gc` 2.26×**, **`js` 1.63×**.
- **Fragmented iteration (50% deleted)**: `DenseSlotMap` is fastest across the 4 backends — **`wasm` 7.19×**, **`native` 4.99×**, **`js` 1.97×**, **`wasm-gc` 1.41×** vs `core/Map`; `SlotMap` hoisted-bounds iteration also beats `core/Map` on `wasm` (**4.40×**), `native` (**3.49×**), and `wasm-gc` (**1.24×**).
