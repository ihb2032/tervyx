# `ihb2032/tervyx/heap` — Cache-Friendly 4-ary Priority Queues (`DaryHeap`, `IndexedHeap`, `TopK`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

Graph shortest-path solvers, event timers, k-way merges, and streaming top-K
pipelines spend most of their CPU time inside priority-queue `push`, `pop`,
priority relaxation, and threshold filtering loops. `ihb2032/tervyx/heap` ships
`@heap.DaryHeap[T]`, `@heap.IndexedHeap[K, P]`, and `@heap.TopK[T]` with zero
internal cross-package dependencies:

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
  - **Python `heapq` (`push_pop`, `replace_top`, `nlargest` / `nsmallest`)**:
    fuses push+pop into a single `sift_down` (or `O(1)` zero-write passthrough
    when `value <= peek()`), and bounds streaming Top-K queries to `O(k)` memory
    via `TopK::largest(k)` / `TopK::smallest(k)` + `merge`.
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
    requiring `K : Hash`. `IndexedHeap::change_priority` guards against
    re-entrant callback mutations via a structural version counter;
    `IndexedHeap::drain_sorted_into` clears the sparse index once and sifts the
    dense `(key, priority)` arrays directly (`sift_down_dense_pairs`) without
    per-pop index removals; `DaryHeap::retain` and `DaryHeap::extract_if`
    restore heap order via `errdefer` if a predicate raises; and `clear()`
    releases GC references in `UninitializedArray` buffers.
- **Hoisted-threshold 4-ary streaming Top-K (`heap/top_k.mbt`)**:
  - `TopK::largest(k)` backs its `k`-slot buffer with a 4-ary min-heap (`data[0]`
    is the minimum admitted item), while `TopK::smallest(k)` uses a 4-ary
    max-heap (`data[0]` is the maximum admitted item). Specialized
    `sift_*_min` / `sift_*_max` routines keep mode checks out of inner loops.
  - `offer_all(values)` checks `keep_largest` once, fills an empty buffer from
    `values[0..<k]` with Floyd `O(k)` heapify when `n >= k`, and hoists
    `mut threshold = data[0]` into a local register variable so rejected stream
    elements perform a single register comparison without loading `self.data` or
    struct fields.
  - `drain_sorted_into(dst)` pops elements worst-to-best into `dst` and reverses
    the appended slice in place to emit best-to-worst order (descending for
    `largest`, ascending for `smallest`) with zero intermediate allocations.

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`heap/heap_common.mbt` + `heap/proof.mbtp`, `proof_enabled = true`, 11 proved goals)**:
  - `dary4_parent`, `dary4_first_child`, & `lemma dary4_bijection`: proves
    `0 <= p < i`, `p == (i - 1) / 4`, `first == i * 4 + 1 > i` without overflow,
    and the exact 4-way parent-child bijection `dary4_parent(first + c) == i`
    for `c in 0..4`.
  - `dary4_child_end`: proves `first <= hi <= len` and `hi - first <= 4`.
  - `heap_reserve_target` & `heap_next_cap`: proves overflow-safe target sizing
    and growth satisfying `res >= max(8, cur_cap, min_needed)` and `res <= 2^28`.
  - `heap_last_parent`: proves for `len >= 2`, `p * 4 + 1 < len` and
    `(p + 1) * 4 + 1 >= len` (exact Floyd `O(n)` heapify boundary).
  - `heap_index_cap`: iterative power-of-two sizing proving exact
    `heap_is_pow2(res)` and `<= 50%` load (`res >= 2 * min_entries` and
    `res >= 8`) without overflow so linear-probing searches and backward-shift
    deletions terminate cleanly.
  - `heap_probe_dist`: proves modular circular probe distance `(b - home) & mask`
    stays strictly within `[0, cap - 1]` for backward-shift compaction.
  - `topk_clamp_k`: proves requested `k` clamps cleanly into `[0, 2^28]`.
  - `topk_next_len`: proves each `TopK` admission keeps `0 <= next_len <= cap`
    and increments by at most 1 when `len < cap`.
  - Scope note: `DaryHeap`, `IndexedHeap`, and `TopK` contain `mut` fields,
    which `moonc-prove 1.0.0-rc2` (`[4207]`) does not yet allow inside
    contracted methods. End-to-end min/max-heap ordering, exact
    Dijkstra-vs-Bellman-Ford verification, 10,000-step differential fuzzing
    against reference models, 2,000-step whitebox structural invariant checks,
    wrap-around backward-shift compaction, and 4-way tournament lanes are
    verified by unit tests with 100% line coverage across the 4 targets.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc2+ca74ebe6d`, `moon bench -p ihb2032/tervyx/heap --target all --release`.

### `DaryHeap[Int32]` vs `moonbitlang/core/priority_queue` (1,000 elements)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_dary_heap_build_1000` (Floyd `O(n)`) | `2.17 µs` | `1.94 µs` | `3.18 µs` | `1.25 µs` |
| `bench_core_pq_build_1000` | `34.45 µs` | `3.55 µs` | `4.37 µs` | `12.32 µs` |
| `bench_dary_heap_push_pop_1000` | `16.15 µs` | `13.97 µs` | `25.95 µs` | `12.70 µs` |
| `bench_core_pq_push_pop_1000` | `119.28 µs` | `44.06 µs` | `26.87 µs` | `69.15 µs` |
| `bench_dary_heap_push_pop_fused_1000` | `2.82 µs` | `1.04 µs` | `1.97 µs` | `946.62 ns` |
| `bench_core_pq_push_then_pop_1000` | `45.18 µs` | `9.99 µs` | `9.00 µs` | `15.42 µs` |
| `bench_dary_heap_drain_sorted_1000` | `15.28 µs` | `14.58 µs` | `24.75 µs` | `12.68 µs` |

### `IndexedHeap[Int32, Int32]` (Dijkstra & In-Place Priority Updates)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_indexed_heap_dijkstra_v256_e2048` | `23.68 µs` | `13.10 µs` | `26.17 µs` | `12.62 µs` |
| `bench_core_pq_lazy_dijkstra_v256_e2048` | `93.33 µs` | `14.05 µs` | `20.63 µs` | `28.58 µs` |
| `bench_indexed_heap_decrease_priority_1000` | `25.52 µs` | `18.22 µs` | `27.60 µs` | `18.66 µs` |
| `bench_indexed_heap_set_pop_1000` | `83.23 µs` | `41.39 µs` | `100.30 µs` | `38.22 µs` |

### `TopK[Int32]` Streaming Selection vs `Array::sort` & `core/priority_queue` (`n = 10,000`)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_top_k_largest_16_of_10000` | `5.67 µs` | `6.14 µs` | `11.31 µs` | `3.25 µs` |
| `bench_array_sort_top_16_of_10000` | `592.73 µs` | `451.34 µs` | `628.74 µs` | `417.81 µs` |
| `bench_top_k_largest_64_of_10000` | `8.27 µs` | `7.74 µs` | `14.70 µs` | `5.70 µs` |
| `bench_core_pq_top_64_of_10000` | `44.93 µs` | `20.29 µs` | `28.80 µs` | `22.55 µs` |
| `bench_top_k_smallest_16_of_10000` | `5.67 µs` | `5.91 µs` | `10.30 µs` | `3.00 µs` |
| `bench_top_k_offer_streaming_10000` | `15.79 µs` | `11.21 µs` | `19.53 µs` | `6.59 µs` |

### Takeaways & Guidance

- **Floyd `O(n)` construction (`build_1000`)**: Beats `core/priority_queue`
  across the 4 targets — **15.88×** on `wasm`, **9.86×** on `native`
  (`1.25 ns`/element), **1.83×** on `wasm-gc`, and **1.37×** on `js`.
- **Full `push` + `pop` cycle (`push_pop_1000`)**: Flat 4-ary layout beats
  `core/priority_queue` across the 4 targets — **7.39×** on `wasm`, **5.44×**
  on `native`, **3.15×** on `wasm-gc`, and **1.04×** on `js`.
- **Fused `push_pop` (`push_pop_fused_1000`)**: Beats `push` + `pop` on
  `core/priority_queue` by **16.29×** on `native` (`946.62 ns`), **16.02×** on
  `wasm`, **9.61×** on `wasm-gc` (`1.04 µs`), and **4.57×** on `js`.
- **Dijkstra & priority relaxation (`IndexedHeap`)**: Direct `buckets` <->
  `bucket_pos` bijection avoids stale duplicate queue entries and hash lookups
  during sifting, beating lazy `core/priority_queue` Dijkstra by **3.94×** on
  `wasm` (`23.68 µs`), **2.26×** on `native` (`12.62 µs`), and **1.07×** on
  `wasm-gc` (`13.10 µs`), while executing 1,000 `decrease_priority` updates in
  `18.22 µs` on `wasm-gc` and `18.66 µs` on `native` (~`18–19 ns`/op). On `js`,
  V8's hidden-class fast path favors lazy pairing-heap tuple pushes when stale
  duplicates are small; choose `IndexedHeap` when bounded `O(V)` memory,
  `remove(key)`, or frequent in-place `decrease_priority` / `change_priority`
  operations are needed, and `DaryHeap` when keys are not updated in place.
- **Streaming fixed-`K` selection (`TopK`)**: Hoisting the threshold into a
  register makes `TopK::largest(16, values=xs)` (`n = 10,000`) **128.6×** faster
  than `Array::sort` on `native` (`3.25 µs`, `0.325 ns`/item), **104.5×** on
  `wasm` (`5.67 µs`), **73.5×** on `wasm-gc` (`6.14 µs`), and **55.6×** on `js`
  (`11.31 µs`), while `TopK::largest(64, values=xs)` beats a bounded
  `core/priority_queue` across the 4 targets — **5.43×** on `wasm`, **3.96×**
  on `native`, **2.62×** on `wasm-gc`, and **1.96×** on `js`.
