# `ihb2032/tervyx/ring`

Fixed-capacity, non-reallocating circular buffers (`RingBuf` and `ByteRing`)
combining Linux `kfifo` / LMAX Disruptor monotonic `head`/`tail` indices,
power-of-two bitmask indexing, bounded back-pressure, sliding-window eviction,
native two-segment bulk blits, and zero-copy cross-wrap `@memscan` scanning.

See [docs/packages/ring.md](../docs/packages/ring.md) for memory layout,
Why3/Z3 formal verification, and 4-backend benchmarks.

## How It Works

- **`RingBuf[T]`**: stores monotonic 32-bit `head` and `tail` counters over a
  power-of-two `UninitializedArray[T]` (`mask = phys_cap - 1`). Logical length
  is `tail - head` in two's-complement arithmetic, so `try_push_back` updates
  `tail` and `pop_front` updates `head` with a single field write and
  branchless `idx & mask` addressing, while enforcing exact logical `capacity()`
  bounds even for non-power-of-two capacities.
- **`ByteRing`**: pairs the same monotonic `(head, tail)` layout over
  `FixedArray[Byte]` with two-segment native bulk blits (`write_bytes`,
  `write_overwrite`, `read_into`, `peek_into`, `read_bytes`, `append_to`,
  `drain_into`) and zero-copy cross-wrap `@memscan` scanning (`find_byte`,
  `find_byte2`, `find_any`, `count_byte`, `is_valid_ascii`, `read_until`,
  `read_until_into`).

## Usage

### Bounded Back-Pressure Queue (`RingBuf`)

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

### Sliding-Window Eviction & Zero-Copy Views (`RingBuf`)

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

### Streaming Framing & Cross-Wrap Scanning (`ByteRing`)

```mbt check
///|
test {
  let br = @ring.ByteRing(16)
  // Advance head so the framed payload wraps around the physical boundary.
  assert_eq(br.write_bytes(b"0123456789ab"), 12)
  assert_eq(br.skip(12), 12)

  assert_eq(br.write_bytes(b"ping\npong\n"), 10)
  assert_eq(br.find_byte(b'\n'), Some(4))
  assert_eq(br.count_byte(b'\n'), 2)
  assert_true(br.is_valid_ascii())

  assert_eq(br.read_until(b'\n'), Some(b"ping\n"))
  let dst : Array[Byte] = []
  assert_true(br.read_until_into(b'\n', dst))
  assert_eq(Bytes::from_array(dst), b"pong\n")
  assert_true(br.is_empty())
}
```
