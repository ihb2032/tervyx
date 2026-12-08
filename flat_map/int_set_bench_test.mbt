///|
test "bench_int_set_insert_1000" (b : @bench.T) {
  b.bench(fn() {
    let s = @flat_map.IntSet([], capacity=1000)
    for i in 0..<1000 {
      ignore(s.insert(i * 17))
    }
    b.keep(s.length())
  })
}

///|
test "bench_core_set_insert_1000" (b : @bench.T) {
  b.bench(fn() {
    let s : Set[Int32] = Set([], capacity=1000)
    for i in 0..<1000 {
      s.insert(i * 17)
    }
    b.keep(s.length())
  })
}

///|
test "bench_int_set_contains_hit_1000" (b : @bench.T) {
  let s = @flat_map.IntSet([], capacity=1000)
  for i in 0..<1000 {
    ignore(s.insert(i * 17))
  }
  b.bench(fn() {
    let mut acc = 0
    for i in 0..<1000 {
      if s.contains(i * 17) {
        acc += 1
      }
    }
    b.keep(acc)
  })
}

///|
test "bench_core_set_contains_hit_1000" (b : @bench.T) {
  let s : Set[Int32] = Set([], capacity=1000)
  for i in 0..<1000 {
    s.insert(i * 17)
  }
  b.bench(fn() {
    let mut acc = 0
    for i in 0..<1000 {
      if s.contains(i * 17) {
        acc += 1
      }
    }
    b.keep(acc)
  })
}

///|
test "bench_int_set_contains_miss_1000" (b : @bench.T) {
  let s = @flat_map.IntSet([], capacity=1000)
  for i in 0..<1000 {
    ignore(s.insert(i * 17))
  }
  b.bench(fn() {
    let mut acc = 0
    for i in 0..<1000 {
      if s.contains(i * 17 + 1) {
        acc += 1
      }
    }
    b.keep(acc)
  })
}

///|
test "bench_core_set_contains_miss_1000" (b : @bench.T) {
  let s : Set[Int32] = Set([], capacity=1000)
  for i in 0..<1000 {
    s.insert(i * 17)
  }
  b.bench(fn() {
    let mut acc = 0
    for i in 0..<1000 {
      if s.contains(i * 17 + 1) {
        acc += 1
      }
    }
    b.keep(acc)
  })
}

///|
test "bench_int_set_intersection_500" (b : @bench.T) {
  let a = @flat_map.IntSet([], capacity=1000)
  let c = @flat_map.IntSet([], capacity=1000)
  for i in 0..<1000 {
    ignore(a.insert(i))
    ignore(c.insert(i + 500))
  }
  b.bench(fn() {
    let inter = a.intersection(c)
    b.keep(inter.length())
  })
}

///|
test "bench_core_set_intersection_500" (b : @bench.T) {
  let a : Set[Int32] = Set([], capacity=1000)
  let c : Set[Int32] = Set([], capacity=1000)
  for i in 0..<1000 {
    a.insert(i)
    c.insert(i + 500)
  }
  b.bench(fn() {
    let inter = a.intersection(c)
    b.keep(inter.length())
  })
}
