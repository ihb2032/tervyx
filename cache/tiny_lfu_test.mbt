///|
test "tiny_lfu_sketch construction defaults and sizing" {
  let d : @cache.TinyLfuSketch = Default::default()
  assert_eq(d.capacity(), 64)
  assert_eq(d.sample_size(), 640)
  assert_eq(d.add_count(), 0)
  debug_inspect(d, content="<TinyLfuSketch: [64, 0, 640]>")

  let tiny = @cache.TinyLfuSketch(capacity=-5)
  assert_eq(tiny.capacity(), 8)
  assert_eq(tiny.sample_size(), 80)

  let small = @cache.TinyLfuSketch(capacity=8)
  assert_eq(small.capacity(), 8)
  assert_eq(tiny, small)

  let rounded = @cache.TinyLfuSketch(capacity=17)
  assert_eq(rounded.capacity(), 32)
  assert_eq(rounded.sample_size(), 320)
  assert_not_eq(small, rounded)
}

///|
test "tiny_lfu_sketch saturation at 15 and clear" {
  let sketch = @cache.TinyLfuSketch(capacity=64)
  for expected in 1..<=15 {
    sketch.increment("hot-key")
    assert_eq(sketch.estimate("hot-key"), expected)
    assert_eq(sketch.add_count(), expected)
  }
  // Further increments on a saturated key do not exceed 15 or inflate add_count.
  for _ in 0..<5 {
    sketch.increment("hot-key")
  }
  assert_eq(sketch.estimate("hot-key"), 15)
  assert_eq(sketch.add_count(), 15)

  // Manual reset_halve halves 15 -> 7
  sketch.reset_halve()
  assert_eq(sketch.estimate("hot-key"), 7)
  assert_eq(sketch.add_count(), 7)

  // Clear resets counters and add_count
  sketch.clear()
  assert_eq(sketch.add_count(), 0)
  assert_eq(sketch.estimate("hot-key"), 0)
}

///|
test "tiny_lfu_sketch automatic aging and cross-backend bit-exactness" {
  // capacity = 8 -> sample_size = 80
  let s = @cache.TinyLfuSketch(capacity=8)
  // Record 10 accesses for key 0x1001U, 6 for 0x2002U, and 64 distinct keys.
  for _ in 0..<10 {
    s.increment_hash32(0x1001U)
  }
  for _ in 0..<6 {
    s.increment_hash32(0x2002U)
  }
  assert_eq(s.add_count(), 16)
  // Record 63 more accesses (total 79, just below threshold 80)
  for i in 0..<63 {
    s.increment_hash((i.to_uint64() + 100UL) * 0x9E37_79B9_7F4A_7C15UL)
  }
  assert_eq(s.add_count(), 79)
  let before_hot = s.estimate_hash32(0x1001U)
  let before_warm = s.estimate_hash32(0x2002U)
  assert_true(before_hot >= 10)
  assert_true(before_warm >= 6)

  // The 80th increment triggers automatic reset_halve().
  s.increment_hash(0xDEAD_BEEF_CAFE_BABEUL)
  assert_true(s.add_count() <= 40)
  assert_eq(s.estimate_hash32(0x1001U), before_hot / 2)
  assert_eq(s.estimate_hash32(0x2002U), before_warm / 2)

  // Golden bit-exact cross-backend snapshot (identical on wasm, wasm-gc, js, native)
  let g = @cache.TinyLfuSketch(capacity=16)
  let mut x : UInt32 = 0x1234_5678U
  for _ in 0..<200 {
    g.increment_hash32(x)
    x = x * 1664525U + 1013904223U
  }
  assert_eq(g.add_count(), 105)
  assert_eq(g.estimate_hash32(0x1234_5678U), 1)
  assert_eq(g.estimate_hash(0x0000_0000_1234_5678UL), 1)
  assert_eq(g.estimate_hash(0xFFFF_FFFF_0000_0000UL), 0)
}

///|
test "tiny_lfu_sketch zipf separation and equality" {
  let a = @cache.TinyLfuSketch(capacity=256)
  let b = @cache.TinyLfuSketch(capacity=256)
  // Hot items accessed 12 times, one-hit wonders accessed once
  for k in 0..<10 {
    for _ in 0..<12 {
      a.increment(k)
      b.increment(k)
    }
  }
  for k in 1000..<1400 {
    a.increment(k)
    b.increment(k)
  }
  assert_eq(a, b)
  for k in 0..<10 {
    assert_true(a.estimate(k) >= 12)
  }
  let mut cold_low = 0
  for k in 1000..<1400 {
    if a.estimate(k) <= 3 {
      cold_low += 1
    }
  }
  assert_true(cold_low >= 390)

  // Same capacity and same add_count, different keys -> not equal
  let x = @cache.TinyLfuSketch(capacity=16)
  let y = @cache.TinyLfuSketch(capacity=16)
  x.increment_hash32(1U)
  y.increment_hash32(2U)
  assert_eq(x.add_count(), y.add_count())
  assert_not_eq(x, y)
}
