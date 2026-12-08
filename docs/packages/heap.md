# `ihb2032/tervyx/heap` — Cache-Friendly 4-ary Priority Queues (`DaryHeap`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

Graph shortest-path solvers, event timers, k-way merges, and streaming top-K
pipelines spend most of their CPU time inside priority-queue `push`, `pop`, and
fused `push_pop` loops. `ihb2032/tervyx/heap` starts with `@heap.DaryHeap[T]` —
a flat 4-ary min-heap with zero internal cross-package dependencies:

- **Cross-language design influences**:
  - **Rust `dary_heap` / C++ Boost `d_ary_heap`**: stores elements in a flat
    4-ary array tree (`children(i) = 4*i + 1 .. 4*i + 4`), halving tree height
    (`log4 n` vs `log2 n`) and placing 4 siblings contiguously in one L1 cache
    line.
  - **Rust `BinaryHeap::Hole` hole-based sifting**: keeps the moving element in
    a local variable during `sift_up` and `sift_down`, shifting winning
    parents/children into the hole and writing the moving item once at its final
    resting index (cutting writes by 2×–3×).
  - **Python `heapq` (`push_pop`, `replace_top`)**: fuses push+pop into a single
    `sift_down` (or `O(1)` zero-write passthrough when `value <= peek()`).
  - **Floyd's `O(n)` bottom-up `heapify`**: builds heaps from slices or
    iterators in linear time (`DaryHeap(values)`, `from_iter`, `retain`,
    `extract_if`).
  - **Go `Append`-into-dst**: `append_to(dst)`, `drain_into(dst)`, and
    `drain_sorted_into(dst)` reuse caller-owned buffers.
- **Tradeoffs**:
  - `DaryHeap[T]` is a min-heap (`peek()` returns the minimum element) with
    no runtime min/max branch inside `sift_up` / `sift_down`, while
    `core/priority_queue` is a max-heap. `sift_down` performs 3 sibling
    comparisons per level instead of 2, which is more than offset by halving
    tree height and pairing 2-way ILP tournament comparisons over contiguous L1
    cache lines.

## 2. MoonBit Data Layout & Multi-Backend Optimization

- **Zero-`Option` flat `UninitializedArray[T]` (`heap/dary_heap.mbt`)**:
  - Valid elements live in `data[0..<len]` (`0 <= len <= cap`) without `Option`
    tagging or per-node GC allocations (`core/priority_queue` allocates binary
    pairing/tree nodes on the heap).
- **Unrolled 4-way tournament `sift_down`**:
  - While `first <= len - 4`, `sift_down` loads all 4 contiguous siblings
    `v0..v3` without per-child bounds checks and reduces them via flat local
    variables (`min(v0, v1)` paired with `min(v2, v3)`, avoiding tuple
    allocations on `wasm` and `js` while exposing 2-way ILP on `native`), with
    a single partial-quad tail loop for the bottom leaf level.

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`heap/heap_common.mbt` + `heap/proof.mbtp`, `proof_enabled = true`, 5 proved goals)**:
  - `dary4_parent`: proves `0 <= p < i` and `p == (i - 1) / 4` for `1 <= i <= 2^28`.
  - `dary4_first_child`: proves `first == i * 4 + 1 > i` without overflow and
    verifies the exact 4-way parent-child bijection
    `dary4_parent(first + c) == i` for `c in 0..4`.
  - `dary4_child_end`: proves `first <= hi <= len` and `hi - first <= 4`.
  - `heap_next_cap`: proves growth satisfies `res >= max(8, cur_cap, min_needed)`
    and `res <= 2^28` without signed 32-bit overflow.
  - `heap_last_parent`: proves for `len >= 2`, `p * 4 + 1 < len` and
    `(p + 1) * 4 + 1 >= len` (exact Floyd `O(n)` heapify boundary).
  - Scope note: `DaryHeap` contains `mut` fields, which `moonc-prove 1.0.0-rc1`
    (`[4207]`) does not yet allow inside contracted methods. End-to-end
    min-heap ordering, 10,000-step differential fuzzing against a reference
    sorted array, 2,000-step whitebox 4-ary heap invariant checks, and all 4
    tournament lanes are verified by unit tests with 100% line coverage across
    the 4 targets.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/heap --target all --release`.

`DaryHeap[Int32]` vs `moonbitlang/core/priority_queue` (1,000 elements):

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_dary_heap_build_1000` (Floyd `O(n)`) | `1.93 µs` | `1.76 µs` | `2.82 µs` | `1.12 µs` |
| `bench_core_pq_build_1000` | `31.13 µs` | `2.89 µs` | `3.77 µs` | `11.56 µs` |
| `bench_dary_heap_push_pop_1000` | `14.03 µs` | `12.15 µs` | `21.62 µs` | `11.37 µs` |
| `bench_core_pq_push_pop_1000` | `97.29 µs` | `33.67 µs` | `27.38 µs` | `60.64 µs` |
| `bench_dary_heap_push_pop_fused_1000` | `2.52 µs` | `2.45 µs` | `1.68 µs` | `940.20 ns` |
| `bench_core_pq_push_then_pop_1000` | `37.21 µs` | `8.51 µs` | `9.07 µs` | `14.30 µs` |
| `bench_dary_heap_drain_sorted_1000` | `13.33 µs` | `12.34 µs` | `21.25 µs` | `11.01 µs` |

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
