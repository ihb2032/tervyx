///|
test "bench_btree_insert_seq_1000" (b : @bench.T) {
  b.bench(fn() {
    let m : @btree.BTreeMap[Int32, Int32] = @btree.BTreeMap::new()
    for i in 0..<1000 {
      ignore(m.set(i, i * 2))
    }
    b.keep(m.length())
  })
}

///|
test "bench_core_sorted_map_insert_seq_1000" (b : @bench.T) {
  b.bench(fn() {
    let m : @sorted_map.SortedMap[Int32, Int32] = @sorted_map.SortedMap([])
    for i in 0..<1000 {
      m.set(i, i * 2)
    }
    b.keep(m.length())
  })
}

///|
test "bench_btree_lookup_1000" (b : @bench.T) {
  let m : @btree.BTreeMap[Int32, Int32] = @btree.BTreeMap::new()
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
test "bench_core_sorted_map_lookup_1000" (b : @bench.T) {
  let m : @sorted_map.SortedMap[Int32, Int32] = @sorted_map.SortedMap([])
  for i in 0..<1000 {
    m.set(i, i * 2)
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
test "bench_btree_iter_1000" (b : @bench.T) {
  let m : @btree.BTreeMap[Int32, Int32] = @btree.BTreeMap::new()
  for i in 0..<1000 {
    ignore(m.set(i, i * 2))
  }
  b.bench(fn() {
    let mut sum = 0
    for _, v in m.iter2() {
      sum += v
    }
    b.keep(sum)
  })
}

///|
test "bench_core_sorted_map_iter_1000" (b : @bench.T) {
  let m : @sorted_map.SortedMap[Int32, Int32] = @sorted_map.SortedMap([])
  for i in 0..<1000 {
    m.set(i, i * 2)
  }
  b.bench(fn() {
    let mut sum = 0
    for _, v in m {
      sum += v
    }
    b.keep(sum)
  })
}

///|
test "bench_btree_range_200_of_1000" (b : @bench.T) {
  let m : @btree.BTreeMap[Int32, Int32] = @btree.BTreeMap::new()
  for i in 0..<1000 {
    ignore(m.set(i, i * 2))
  }
  b.bench(fn() {
    let mut sum = 0
    for _, v in m.range(400, 599) {
      sum += v
    }
    b.keep(sum)
  })
}
