# `ihb2032/tervyx/cache`

Bounded high-hit-rate caching primitives and frequency sketches:

- **`S3FifoCache[K, V]`** (default recommended for scan-heavy or skewed
  workloads): SOSP'23 S3-FIFO cache partitioning capacity into a Small FIFO
  queue (~10%), Main FIFO queue (~90%) with 2-bit saturating frequencies
  (`0..=3`, **zero linked-list pointer writes on hits**), and a single-array
  4-way set-associative FIFO Ghost directory retaining zero evicted keys or
  values.
- **`LruCache[K, V]`** + **`#valtype CacheStats`**: fixed-capacity
  Least-Recently-Used cache backed by flat Structure-of-Arrays (`UninitializedArray`
  keys/values + `FixedArray` intrusive `prev`/`next` links) and a fixed
  `<= 50%`-load open-addressing index with tombstone-free backward-shift
  deletion, zero per-entry heap allocations after construction, zero-`BigInt`
  split-`Int32` stats counters on `js`, OCaml `change` / `update`, and Go-style
  `append_to` / `drain_into`.
- **`TinyLfuSketch`**: cache-line-blocked 4-bit Count-Min frequency sketch with
  periodic SWAR halving aging modeled after Java Caffeine's `FrequencySketch`
  (W-TinyLFU), with a bit-exact zero-`BigInt` `js` backend.

See [docs/packages/cache.md](../docs/packages/cache.md) for memory layout,
Why3/Z3 formal verification, and 4-backend benchmarks.

## Usage

### Scan-Resistant Caching (`S3FifoCache`)

```mbt check
///|
test {
  let cache : @cache.S3FifoCache[Int32, Int32] = S3FifoCache(10)
  // Warm 4 hot working-set entries.
  for k in 0..<4 {
    ignore(cache.set(k, k * 10))
    ignore(cache.get(k))
    ignore(cache.get(k))
  }
  // Stream one-hit scan keys larger than cache capacity.
  for scan in 100..<115 {
    ignore(cache.set(scan, scan))
  }
  // Hot entries promoted to Main survive the one-hit scan.
  let mut survived = 0
  for k in 0..<4 {
    if cache.peek(k) is Some(_) {
      survived += 1
    }
  }
  assert_true(survived >= 3)
}
```

### Fixed-Capacity LRU Cache (`LruCache`)

```mbt check
///|
test {
  let lru : @cache.LruCache[String, Int32] = LruCache(2)
  assert_eq(lru.set("a", 1), None)
  assert_eq(lru.set("b", 2), None)
  // Promoting "a" makes "b" the eviction victim.
  assert_eq(lru.get("a"), Some(1))
  assert_eq(lru.set_evicting("c", 3), Some(("b", 2)))
  assert_eq(lru.peek("b"), None)
  assert_eq(lru.to_array(), [("c", 3), ("a", 1)])

  // Single-lookup OCaml-style `update` & `CacheStats`.
  lru.update("a", cur => cur.unwrap_or(0) + 10)
  assert_eq(lru.peek("a"), Some(11))
  assert_eq(lru.stats().hits(), 1L)
  assert_eq(lru.stats().evictions(), 1L)
}
```

### Frequency Admission & Aging (`TinyLfuSketch`)

```mbt check
///|
test {
  let sketch = @cache.TinyLfuSketch(capacity=64)
  for _ in 0..<8 {
    sketch.increment("popular")
  }
  sketch.increment("one-hit")

  assert_true(sketch.estimate("popular") >= 8)
  assert_true(sketch.estimate("popular") > sketch.estimate("one-hit"))

  // Periodic aging halves recorded frequencies (`8 -> 4`).
  sketch.reset_halve()
  assert_eq(sketch.estimate("popular"), 4)
}
```
