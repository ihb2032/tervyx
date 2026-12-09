# `ihb2032/tervyx/heap`

Cache-friendly priority queue primitives built around a flat 4-ary heap layout:

- **`DaryHeap[T]`**: 4-ary min-heap backed by a flat `UninitializedArray[T]`
  buffer with half the tree height (`log4 n`) of a binary heap, hole-based
  `sift_up` / `sift_down`, unrolled 4-way tournament child selection, Floyd's
  `O(n)` bottom-up `heapify`, Python `heapq`-style single-sift `push_pop` and
  `replace_top`, and Go-style `append_to` / `drain_into` / `drain_sorted_into`.
- **`IndexedHeap[K, P]`**: addressable 4-ary min-priority queue mapping unique
  keys `K : Eq + Hash` to priorities `P : Compare` with `O(1)` lookup
  (`contains`, `get_priority`, `peek`), `O(log n)` in-place priority updates
  (`set`, `decrease_priority`, `increase_priority`, OCaml-style
  `change_priority`) and arbitrary-key `remove` via a direct
  `buckets[pos]` <-> `bucket_pos[b]` bijection.
- **`TopK[T]`**: fixed-`K` zero-allocation streaming selector (`TopK::largest`
  / `TopK::smallest`) backed by a flat 4-ary heap with Floyd `O(k)` initial
  build, hoisted-threshold batch scanning (`offer_all`), parallel `merge`, and
  in-place best-to-worst `drain_sorted_into`.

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

### Addressable `IndexedHeap[K, P]` Priority Relaxation

```mbt check
///|
test {
  let pq : @heap.IndexedHeap[String, Int32] = IndexedHeap([
    ("a", 50),
    ("b", 20),
    ("c", 35),
  ])
  assert_eq(pq.peek(), Some(("b", 20)))

  // Relax `"a"` to a lower priority in O(log n) without duplicate entries.
  assert_true(pq.decrease_priority("a", 5))
  assert_eq(pq.peek(), Some(("a", 5)))

  // Atomic 4-way transition via `change_priority`.
  pq.change_priority("c", cur => cur.map(p => p - 25))
  assert_eq(pq.remove("b"), Some(20))

  let out : Array[(String, Int32)] = []
  pq.drain_sorted_into(out)
  assert_eq(out, [("a", 5), ("c", 10)])
}
```

### Streaming Fixed-`K` Selection with `TopK[T]`

```mbt check
///|
test {
  let top = @heap.TopK::largest(3)
  top.offer_all([10, 4, 25, 8, 19, 3, 42, 17])
  assert_eq(top.peek_threshold(), Some(19))
  assert_eq(top.to_sorted_array(), [42, 25, 19])

  let bot = @heap.TopK::smallest(3, values=[10, 4, 25, 8, 19, 3, 42, 17])
  assert_eq(bot.peek_threshold(), Some(8))
  let out : Array[Int32] = []
  bot.drain_sorted_into(out)
  assert_eq(out, [3, 4, 8])
}
```
