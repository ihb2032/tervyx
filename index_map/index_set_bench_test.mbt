///|
test "bench_index_set_insert_1000" (b : @bench.T) {
  b.bench(fn() {
    let s : @index_map.IndexSet[Int32] = IndexSet([], capacity=1000)
    for i in 0..<1000 {
      ignore(s.insert(i * 31 + 7))
    }
    b.keep(s.length())
  })
}

///|
test "bench_core_set_insert_1000" (b : @bench.T) {
  b.bench(fn() {
    let s : Set[Int32] = Set([], capacity=1000)
    for i in 0..<1000 {
      s.insert(i * 31 + 7)
    }
    b.keep(s.length())
  })
}

///|
test "bench_index_set_each_1000" (b : @bench.T) {
  let s : @index_map.IndexSet[Int32] = IndexSet([], capacity=1000)
  for i in 0..<1000 {
    ignore(s.insert(i * 31 + 7))
  }
  b.bench(fn() {
    let mut sum = 0
    s.each(k => sum += k)
    b.keep(sum)
  })
}

///|
test "bench_core_set_each_1000" (b : @bench.T) {
  let s : Set[Int32] = Set([], capacity=1000)
  for i in 0..<1000 {
    s.insert(i * 31 + 7)
  }
  b.bench(fn() {
    let mut sum = 0
    s.each(k => sum += k)
    b.keep(sum)
  })
}

///|
test "bench_index_set_intersection_500" (b : @bench.T) {
  let a : @index_map.IndexSet[Int32] = IndexSet([], capacity=500)
  let bset : @index_map.IndexSet[Int32] = IndexSet([], capacity=500)
  for i in 0..<500 {
    ignore(a.insert(i * 2))
    ignore(bset.insert(i * 2 + (if i % 2 == 0 { 0 } else { 1 })))
  }
  b.bench(fn() { b.keep(a.intersection(bset).length()) })
}

///|
test "bench_core_set_intersection_500" (b : @bench.T) {
  let a : Set[Int32] = Set([], capacity=500)
  let bset : Set[Int32] = Set([], capacity=500)
  for i in 0..<500 {
    a.insert(i * 2)
    bset.insert(i * 2 + (if i % 2 == 0 { 0 } else { 1 }))
  }
  b.bench(fn() { b.keep(a.intersection(bset).length()) })
}

///|
test "bench_index_set_swap_remove_500" (b : @bench.T) {
  let base : Array[Int32] = Array::makei(1000, i => i * 31 + 7)
  b.bench(fn() {
    let s : @index_map.IndexSet[Int32] = IndexSet(base)
    let mut removed = 0
    for i in 0..<500 {
      if s.swap_remove(i * 31 + 7) {
        removed += 1
      }
    }
    b.keep(removed)
  })
}

///|
test "bench_core_set_remove_500" (b : @bench.T) {
  let base : Array[Int32] = Array::makei(1000, i => i * 31 + 7)
  b.bench(fn() {
    let s : Set[Int32] = Set(base)
    let mut removed = 0
    for i in 0..<500 {
      if s.remove_and_check(i * 31 + 7) {
        removed += 1
      }
    }
    b.keep(removed)
  })
}
