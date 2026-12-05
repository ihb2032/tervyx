///|
test "bench_int_map_insert_1000" (b : @bench.T) {
  b.bench(fn() {
    let m : @flat_map.IntMap[Int32] = @flat_map.IntMap([], capacity=1000)
    for i in 0..<1000 {
      ignore(m.set(i, i * 2))
    }
    b.keep(m.length())
  })
}

///|
test "bench_int_map_hit_1000" (b : @bench.T) {
  let m : @flat_map.IntMap[Int32] = @flat_map.IntMap([], capacity=1000)
  for i in 0..<1000 {
    ignore(m.set(i, i * 2))
  }
  b.bench(fn() {
    let mut sum = 0
    for i in 0..<1000 {
      if m.get(i) is Some(v) {
        sum += v
      }
    }
    b.keep(sum)
  })
}

///|
test "bench_int_map_miss_1000" (b : @bench.T) {
  let m : @flat_map.IntMap[Int32] = @flat_map.IntMap([], capacity=1000)
  for i in 0..<1000 {
    ignore(m.set(i, i * 2))
  }
  b.bench(fn() {
    let mut hits = 0
    for i in 1000..<2000 {
      if m.contains(i) {
        hits += 1
      }
    }
    b.keep(hits)
  })
}
