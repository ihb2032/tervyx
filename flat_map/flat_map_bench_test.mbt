///|
test "bench_flat_hash_map_insert_1000" (b : @bench.T) {
  b.bench(fn() {
    let m : @flat_map.FlatHashMap[Int32, Int32] = @flat_map.FlatHashMap(
      [],
      capacity=1000,
    )
    for i in 0..<1000 {
      ignore(m.set(i, i * 2))
    }
    b.keep(m.length())
  })
}

///|
test "bench_core_hashmap_insert_1000" (b : @bench.T) {
  b.bench(fn() {
    let m : @hashmap.HashMap[Int32, Int32] = @hashmap.HashMap([], capacity=1000)
    for i in 0..<1000 {
      m.set(i, i * 2)
    }
    b.keep(m.length())
  })
}

///|
test "bench_flat_hash_map_hit_1000" (b : @bench.T) {
  let m : @flat_map.FlatHashMap[Int32, Int32] = @flat_map.FlatHashMap(
    [],
    capacity=1000,
  )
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
test "bench_core_hashmap_hit_1000" (b : @bench.T) {
  let m : @hashmap.HashMap[Int32, Int32] = @hashmap.HashMap([], capacity=1000)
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
test "bench_flat_hash_map_miss_1000" (b : @bench.T) {
  let m : @flat_map.FlatHashMap[Int32, Int32] = @flat_map.FlatHashMap(
    [],
    capacity=1000,
  )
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

///|
test "bench_core_hashmap_miss_1000" (b : @bench.T) {
  let m : @hashmap.HashMap[Int32, Int32] = @hashmap.HashMap([], capacity=1000)
  for i in 0..<1000 {
    m.set(i, i * 2)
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

///|
test "bench_sorted_flat_map_get_128" (b : @bench.T) {
  let pairs : Array[(Int32, Int32)] = Array(capacity=128)
  for i in 0..<128 {
    pairs.push((i * 2, i))
  }
  let m = @flat_map.SortedFlatMap::from_sorted_array(pairs)
  b.bench(fn() {
    let mut sum = 0
    for i in 0..<128 {
      if m.get(i * 2) is Some(v) {
        sum += v
      }
    }
    b.keep(sum)
  })
}

///|
test "bench_core_sorted_map_get_128" (b : @bench.T) {
  let m : @sorted_map.SortedMap[Int32, Int32] = @sorted_map.SortedMap([])
  for i in 0..<128 {
    m.set(i * 2, i)
  }
  b.bench(fn() {
    let mut sum = 0
    for i in 0..<128 {
      if m.get(i * 2) is Some(v) {
        sum += v
      }
    }
    b.keep(sum)
  })
}
