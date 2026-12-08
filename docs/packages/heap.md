# `ihb2032/tervyx/heap` — Cache-Friendly 4-ary Priority Queues (`DaryHeap`, `IndexedHeap`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

Graph shortest-path solvers, event timers, k-way merges, and streaming top-K
pipelines spend most of their CPU time inside priority-queue `push`, `pop`,
priority relaxation, and fused `push_pop` loops. `ihb2032/tervyx/heap` ships
`@heap.DaryHeap[T]` and `@heap.IndexedHeap[K, P]` with zero internal
cross-package dependencies:

- **Cross-language design influences**:
  - **Rust `dary_heap` / C++ Boost `d_ary_heap`**: stores elements in a flat
    4-ary array tree (`children(i) = 4*i + 1 .. 4*i + 4`), halving tree height
    (`log4 n` vs `log2 n`) and placing 4 siblings contiguously in one L1 cache
    line.
  - **Rust `BinaryHeap::Hole` hole-based sifting**: keeps the moving element in
    a local variable during `sift_up` and `sift_down`, shifting winning
    parents/children into the hole and writing the moving item once at its final
    resting index (cutting writes by 2×–3×).
  - **Java Sedgewick `IndexMinPQ` / Rust `priority-queue` (`IndexedHeap[K, P]`)**:
    maintains a live key-to-heap-position index so `decrease_priority`,
    `increase_priority`, `set`, and `remove` run in `O(log n)` without stale
    duplicate entries accumulating in the queue.
  - **OCaml Jane Street `Core` (`change_priority`)**: exposes a single-lookup
    4-state transition `(P?) -> P?` on `IndexedHeap` (insert, keep, update, or
    remove).
  - **Python `heapq` (`push_pop`, `replace_top`)**: fuses push+pop into a single
    `sift_down` (or `O(1)` zero-write passthrough when `value <= peek()`).
  - **Floyd's `O(n)` bottom-up `heapify`**: builds heaps from slices or
    iterators in linear time (`DaryHeap(values)`, `from_iter`, `retain`,
    `extract_if`).
  - **Go `Append`-into-dst**: `append_to(dst)`, `drain_into(dst)`, and
    `drain_sorted_into(dst)` reuse caller-owned buffers.
- **Tradeoffs**:
  - `DaryHeap[T]` and `IndexedHeap[K, P]` are min-heaps (`peek()` returns the
    minimum element) with no runtime min/max branch inside `sift_up` /
    `sift_down`, while `core/priority_queue` is a max-heap. `sift_down` performs
    3 sibling comparisons per level instead of 2, which is more than offset by
    halving tree height and pairing 2-way ILP tournament comparisons over
    contiguous L1 cache lines.
  - `IndexedHeap[K, P]` trades an extra `<= 50%`-load flat open-addressed index
    table (`bucket_pos` + `bucket_hashes`) and parallel `buckets[pos]` array for
    `O(1)` key lookup and bounded `O(V)` queue footprint in Dijkstra / A* /
    dynamic timer cancellation, avoiding `O(E)` stale-entry bloat.

## 2. MoonBit Data Layout & Multi-Backend Optimization

- **Zero-`Option` flat `UninitializedArray[T]` (`heap/dary_heap.mbt`)**:
  - Valid elements live in `data[0..<len]` (`0 <= len <= cap`) without `Option`
    tagging or per-node GC allocations (`core/priority_queue` allocates binary
    pairing/tree nodes on the heap).
- **Unrolled 4-way tournament `sift_down`**:
  - While `first <= len - 4`, `sift_down` loads 4 contiguous siblings `v0..v3`
    without per-child bounds checks and reduces them via flat local variables
    (`min(v0, v1)` paired with `min(v2, v3)`, avoiding tuple allocations on
    `wasm` and `js` while exposing 2-way ILP on `native`), with a single
    partial-quad tail loop for the bottom leaf level.
- **Direct `buckets[pos]` <-> `bucket_pos[b]` bijection (`heap/indexed_heap.mbt`)**:
  - Parallel dense heap arrays (`keys`, `pris`, `hashes`, `buckets`) hold live
    items in `0..<len`, while a power-of-two `<= 50%` open-addressed hash table
    (`bucket_pos`, `bucket_hashes`) maps each key directly to its current heap
    index `pos`.
  - Storing `buckets[pos] = b` eliminates hash probes during `sift_up` and
    `sift_down`: moving a heap entry from `src` to `hole` updates
    `bucket_pos[buckets[src]] = hole` in a single `O(1)` array write, and
    `pop()` already knows the root's bucket `b = buckets[0]` in `O(1)` with zero
    re-hashing.
  - Deletions use tombstone-free backward-shift Robin-Hood compaction that
    updates `buckets[moved_pos] = hole` in lockstep, keeping probe chains short
    under heavy insert/remove churn.
  - Empty `IndexedHeap` instances share a 1-slot sentinel `bucket_pos = [-1]`
    with `mask = 0`, removing `bucket_cap == 0` branches from read/lookup hot
    paths (`contains`, `get_priority`, `decrease_priority`, `remove`).
  - Hot `sift_up` and `sift_down` loops use bitshifts (`(hole - 1) >> 2` and
    `(hole << 2) + 1`) rather than integer division or multiplication, avoiding
    JS floating-point division and `Math.imul` overhead while matching the
    Z3-proved 4-ary parent/child formulas.
  - `Eq` compares two `IndexedHeap` instances via cached `hashes` without
    requiring `K : Hash`.

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`heap/heap_common.mbt` + `heap/proof.mbtp`, `proof_enabled = true`, 8 proved goals)**:
  - `dary4_parent`: proves `0 <= p < i` and `p == (i - 1) / 4` for `1 <= i <= 2^28`.
  - `dary4_first_child`: proves `first == i * 4 + 1 > i` without overflow and
    verifies the exact 4-way parent-child bijection
    `dary4_parent(first + c) == i` for `c in 0..4`.
  - `dary4_child_end`: proves `first <= hi <= len` and `hi - first <= 4`.
  - `heap_next_cap`: proves growth satisfies `res >= max(8, cur_cap, min_needed)`
    and `res <= 2^28` without signed 32-bit overflow.
  - `heap_last_parent`: proves for `len >= 2`, `p * 4 + 1 < len` and
    `(p + 1) * 4 + 1 >= len` (exact Floyd `O(n)` heapify boundary).
  - `grow_heap_index`: proves power-of-two doubling termination and upper bound
    (`<= 2^28`) for the `IndexedHeap` open-addressed hash table.
  - `heap_index_cap`: proves power-of-two bucket capacity guarantees `<= 50%`
    load (`res >= 2 * min_entries` and `res >= 8`) so linear-probing searches
    and backward-shift deletions terminate cleanly.
  - `heap_probe_dist`: proves modular circular probe distance `(b - home) & mask`
    stays strictly within `[0, cap - 1]` for backward-shift compaction.
  - Scope note: `DaryHeap` and `IndexedHeap` contain `mut` fields, which
    `moonc-prove 1.0.0-rc1` (`[4207]`) does not yet allow inside contracted
    methods. End-to-end min-heap ordering, exact Dijkstra-vs-Bellman-Ford
    verification, 10,000-step differential fuzzing against reference models,
    2,000-step whitebox heap + bijection invariant checks, wrap-around
    backward-shift compaction, and 4-way tournament lanes are verified by unit
    tests with 100% line coverage across the 4 targets.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/heap --target all --release`.

### `DaryHeap[Int32]` vs `moonbitlang/core/priority_queue` (1,000 elements)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_dary_heap_build_1000` (Floyd `O(n)`) | `1.93 µs` | `1.76 µs` | `2.82 µs` | `1.12 µs` |
| `bench_core_pq_build_1000` | `31.13 µs` | `2.89 µs` | `3.77 µs` | `11.56 µs` |
| `bench_dary_heap_push_pop_1000` | `14.03 µs` | `12.15 µs` | `21.62 µs` | `11.37 µs` |
| `bench_core_pq_push_pop_1000` | `97.29 µs` | `33.67 µs` | `27.38 µs` | `60.64 µs` |
| `bench_dary_heap_push_pop_fused_1000` | `2.52 µs` | `2.45 µs` | `1.68 µs` | `940.20 ns` |
| `bench_core_pq_push_then_pop_1000` | `37.21 µs` | `8.51 µs` | `9.07 µs` | `14.30 µs` |
| `bench_dary_heap_drain_sorted_1000` | `13.33 µs` | `12.34 µs` | `21.25 µs` | `11.01 µs` |

### `IndexedHeap[Int32, Int32]` (Dijkstra & In-Place Priority Updates)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_indexed_heap_dijkstra_v256_e2048` | `21.00 µs` | `12.65 µs` | `27.33 µs` | `11.52 µs` |
| `bench_core_pq_lazy_dijkstra_v256_e2048` | `74.06 µs` | `14.30 µs` | `18.76 µs` | `28.25 µs` |
| `bench_indexed_heap_decrease_priority_1000` | `21.61 µs` | `17.51 µs` | `24.07 µs` | `17.12 µs` |
| `bench_indexed_heap_set_pop_1000` | `70.45 µs` | `39.49 µs` | `86.45 µs` | `36.16 µs` |

### Takeaways & Guidance

- **Floyd `O(n)` construction (`build_1000`)**: Beats `core/priority_queue`
  across the 4 targets — **16.13×** on `wasm`, **10.32×** on `native`
  (`1.12 ns`/element), **1.64×** on `wasm-gc`, and **1.34×** on `js`.
- **Full `push` + `pop` cycle (`push_pop_1000`)**: Flat 4-ary layout beats
  `core/priority_queue` across the 4 targets — **6.93×** on `wasm`, **5.33×**
  on `native`, **2.77×** on `wasm-gc`, and **1.27×** on `js`.
- **Fused `push_pop` (`push_pop_fused_1000`)**: Beats `push` + `pop` on
  `core/priority_queue` by **15.21×** on `native` (`940.20 ns`), **14.77×** on
  `wasm`, **5.40×** on `js`, and **3.47×** on `wasm-gc`.
- **Dijkstra & priority relaxation (`IndexedHeap`)**: Direct `buckets` <->
  `bucket_pos` bijection avoids stale duplicate queue entries and hash lookups
  during sifting, beating lazy `core/priority_queue` Dijkstra by **3.53×** on
  `wasm` (`21.00 µs`), **2.45×** on `native` (`11.52 µs`), and **1.13×** on
  `wasm-gc` (`12.65 µs`), while executing 1,000 `decrease_priority` updates in
  `17.12 µs` on `native` (~`17 ns`/op) and `17.51 µs` on `wasm-gc`. On `js`,
  V8's hidden-class fast path favors lazy pairing-heap tuple pushes when stale
  duplicates are small; choose `IndexedHeap` when bounded `O(V)` memory,
  `remove(key)`, or frequent in-place `decrease_priority` / `change_priority`
  operations are needed, and `DaryHeap` when keys are not updated in place.
