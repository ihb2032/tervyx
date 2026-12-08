# `ihb2032/tervyx/ring`

Fixed-capacity, non-reallocating circular buffer (`RingBuf`) combining Linux
`kfifo` / LMAX Disruptor monotonic `head`/`tail` indices, power-of-two bitmask
indexing, bounded back-pressure, sliding-window eviction, zero-copy dual-slice
views, and caller-buffer bulk export.

See [docs/packages/ring.md](../docs/packages/ring.md) for memory layout,
Why3/Z3 formal verification, and 4-backend benchmarks.

## How It Works

- **Monotonic `head`/`tail` + bitmask indexing**: stores `head` and `tail` as
  monotonic 32-bit counters over a power-of-two `UninitializedArray[T]` backing
  buffer (`mask = phys_cap - 1`). Logical length is `tail - head` in
  two's-complement arithmetic, so `try_push_back` updates `tail` and
  `pop_front` updates `head` with a single field write and branchless
  `idx & mask` addressing.
- **Exact logical bound**: when `capacity` is not a power of two (such as `3`
  or `100`), the backing array rounds up to the next power of two for bitmask
  indexing while `capacity()` and eviction enforce the exact requested bound.
- **Contiguous segment operations**: `as_views`, `append_to`, `drain_into`, and
  `each` split the circular range via the formally proved `ring_first_len`
  helper into at most two contiguous physical slices, delegating bulk copies to
  native `Array::append` blits.

## Usage

### Bounded Back-Pressure Queue

```mbt check
///|
test {
  let q : @ring.RingBuf[Int32] = RingBuf(3)
  assert_true(q.try_push_back(10))
  assert_true(q.try_push_back(20))
  assert_true(q.try_push_back(30))
  assert_false(q.try_push_back(40))
  assert_true(q.is_full())

  assert_eq(q.pop_front(), Some(10))
  assert_eq(q.front(), Some(20))
  assert_eq(q.back(), Some(30))
}
```

### Sliding-Window Eviction

```mbt check
///|
test {
  let win : @ring.RingBuf[Int32] = RingBuf(3)
  assert_eq(win.push_overwrite(1), None)
  assert_eq(win.push_overwrite(2), None)
  assert_eq(win.push_overwrite(3), None)
  assert_eq(win.push_overwrite(4), Some(1))
  assert_eq(win.push_overwrite(5), Some(2))
  debug_inspect(win, content="<RingBuf: [3, 4, 5]>")
}
```

### Zero-Copy Views & Bulk Caller-Buffer Reuse

```mbt check
///|
test {
  let rb : @ring.RingBuf[Int32] = RingBuf(4)
  for i in 1..<=6 {
    ignore(rb.push_overwrite(i))
  }
  let (first, second) = rb.as_views()
  assert_eq(first.to_owned(), [3, 4])
  assert_eq(second.to_owned(), [5, 6])

  let out : Array[Int32] = []
  rb.drain_into(out)
  assert_eq(out, [3, 4, 5, 6])
  assert_true(rb.is_empty())
}
```
