# `ihb2032/tervyx/heap`

Cache-friendly priority queue primitives built around a flat 4-ary heap layout,
starting with `DaryHeap[T]`:

- **`DaryHeap[T]`**: 4-ary min-heap backed by a flat `UninitializedArray[T]`
  buffer with half the tree height (`log4 n`) of a binary heap, hole-based
  `sift_up` / `sift_down`, unrolled 4-way tournament child selection, Floyd's
  `O(n)` bottom-up `heapify`, Python `heapq`-style single-sift `push_pop` and
  `replace_top`, and Go-style `append_to` / `drain_into` / `drain_sorted_into`.

See [docs/packages/heap.md](../docs/packages/heap.md) for memory layout,
Why3/Z3 formal verification, and 4-backend benchmarks.

## Usage

### 4-ary Min-Heap, Floyd Build & Single-Sift `push_pop` / `replace_top`

```mbt check
///|
test {
  let h = @heap.DaryHeap([9, 3, 7, 1, 5])
  assert_eq(h.peek(), Some(1))

  // `push_pop(0)` returns `0` in O(1) without mutating the heap.
  assert_eq(h.push_pop(0), 0)
  // `push_pop(4)` pops `1` and sifts `4` down in a single pass.
  assert_eq(h.push_pop(4), 1)
  assert_eq(h.replace_top(8), Some(3))

  let sorted : Array[Int32] = []
  h.drain_sorted_into(sorted)
  assert_eq(sorted, [4, 5, 7, 8, 9])
  assert_true(h.is_empty())
}
```
