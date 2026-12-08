///|
test "bench_tiny_lfu_increment_1000" (b : @bench.T) {
  let sketch = @cache.TinyLfuSketch(capacity=1024)
  b.bench(fn() {
    let mut x : UInt32 = 1U
    for _ in 0..<1000 {
      sketch.increment_hash32(x)
      x = x * 1664525U + 1013904223U
    }
    b.keep(sketch.add_count())
  })
}

///|
test "bench_core_map_freq_increment_1000" (b : @bench.T) {
  let counts : Map[Int32, Int32] = Map([], capacity=1024)
  b.bench(fn() {
    counts.clear()
    let mut x : UInt32 = 1U
    for _ in 0..<1000 {
      let k = (x & 1023U).reinterpret_as_int()
      let cur = counts.get(k).unwrap_or(0)
      counts.set(k, if cur < 15 { cur + 1 } else { 15 })
      x = x * 1664525U + 1013904223U
    }
    b.keep(counts.length())
  })
}

///|
test "bench_tiny_lfu_estimate_1000" (b : @bench.T) {
  let sketch = @cache.TinyLfuSketch(capacity=1024)
  for i in 0..<1000 {
    sketch.increment_hash32(i.reinterpret_as_uint())
  }
  b.bench(fn() {
    let mut sum = 0
    for i in 0..<1000 {
      sum += sketch.estimate_hash32(i.reinterpret_as_uint())
    }
    b.keep(sum)
  })
}

///|
test "bench_core_map_freq_lookup_1000" (b : @bench.T) {
  let counts : Map[Int32, Int32] = Map([], capacity=1024)
  for i in 0..<1000 {
    counts.set(i, 1)
  }
  b.bench(fn() {
    let mut sum = 0
    for i in 0..<1000 {
      sum += counts.get(i).unwrap_or(0)
    }
    b.keep(sum)
  })
}

///|
test "bench_tiny_lfu_reset_halve_1024" (b : @bench.T) {
  let sketch = @cache.TinyLfuSketch(capacity=1024)
  for i in 0..<4096 {
    sketch.increment_hash32(i.reinterpret_as_uint())
  }
  b.bench(fn() {
    sketch.reset_halve()
    b.keep(sketch.add_count())
  })
}
