# `ihb2032/tervyx/cache`

Bounded high-hit-rate caching primitives and frequency sketches:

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

### Pre-Hashed Fast Paths

```mbt check
///|
test {
  let sketch = @cache.TinyLfuSketch(capacity=32)
  sketch.increment_hash32(0x1234_5678U)
  sketch.increment_hash32(0x1234_5678U)
  assert_eq(sketch.estimate_hash32(0x1234_5678U), 2)

  sketch.clear()
  assert_eq(sketch.add_count(), 0)
  assert_eq(sketch.estimate_hash32(0x1234_5678U), 0)
}
```
