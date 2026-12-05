///|
test "bench_slot_map_lookup_1000" (b : @bench.T) {
  let sm : @slot_map.SlotMap[Int32] = @slot_map.SlotMap::new(capacity=1000)
  let keys : Array[@slot_map.Key] = Array(capacity=1000)
  for i in 0..<1000 {
    keys.push(sm.insert(i))
  }
  b.bench(fn() {
    let mut sum = 0
    for k in keys {
      if sm.get(k) is Some(v) {
        sum += v
      }
    }
    b.keep(sum)
  })
}

///|
test "bench_core_map_int_lookup_1000" (b : @bench.T) {
  let m : Map[Int32, Int32] = Map([], capacity=1000)
  for i in 0..<1000 {
    m[i] = i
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
test "bench_dense_slot_map_iter_fragmented_1000" (b : @bench.T) {
  let dsm : @slot_map.DenseSlotMap[Int32] = @slot_map.DenseSlotMap::new(
    capacity=1000,
  )
  let keys : Array[@slot_map.Key] = Array(capacity=1000)
  for i in 0..<1000 {
    keys.push(dsm.insert(i))
  }
  // Delete 50% of entries to create fragmentation.
  for i in 0..<500 {
    ignore(dsm.remove(keys[i * 2]))
  }
  b.bench(fn() {
    let mut sum = 0
    for v in dsm.values() {
      sum += v
    }
    b.keep(sum)
  })
}

///|
test "bench_slot_map_iter_fragmented_1000" (b : @bench.T) {
  let sm : @slot_map.SlotMap[Int32] = @slot_map.SlotMap::new(capacity=1000)
  let keys : Array[@slot_map.Key] = Array(capacity=1000)
  for i in 0..<1000 {
    keys.push(sm.insert(i))
  }
  for i in 0..<500 {
    ignore(sm.remove(keys[i * 2]))
  }
  b.bench(fn() {
    let mut sum = 0
    for v in sm.values() {
      sum += v
    }
    b.keep(sum)
  })
}

///|
test "bench_core_map_iter_fragmented_1000" (b : @bench.T) {
  let m : Map[Int32, Int32] = Map([], capacity=1000)
  for i in 0..<1000 {
    m[i] = i
  }
  for i in 0..<500 {
    m.remove(i * 2)
  }
  b.bench(fn() {
    let mut sum = 0
    for _, v in m {
      sum += v
    }
    b.keep(sum)
  })
}
