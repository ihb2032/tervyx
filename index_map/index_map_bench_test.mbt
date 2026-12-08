///|
test "bench_index_map_insert_1000" (b : @bench.T) {
  b.bench(fn() {
    let m : @index_map.IndexMap[Int32, Int32] = IndexMap([], capacity=1000)
    for i in 0..<1000 {
      ignore(m.set(i * 31 + 7, i))
    }
    b.keep(m.length())
  })
}

///|
test "bench_core_map_insert_1000" (b : @bench.T) {
  b.bench(fn() {
    let m : Map[Int32, Int32] = Map([], capacity=1000)
    for i in 0..<1000 {
      m.set(i * 31 + 7, i)
    }
    b.keep(m.length())
  })
}

///|
test "bench_index_map_hit_1000" (b : @bench.T) {
  let m : @index_map.IndexMap[Int32, Int32] = IndexMap([], capacity=1000)
  for i in 0..<1000 {
    ignore(m.set(i * 31 + 7, i))
  }
  b.bench(fn() {
    let mut sum = 0
    for i in 0..<1000 {
      match m.get(i * 31 + 7) {
        Some(v) => sum += v
        None => ()
      }
    }
    b.keep(sum)
  })
}

///|
test "bench_core_map_hit_1000" (b : @bench.T) {
  let m : Map[Int32, Int32] = Map([], capacity=1000)
  for i in 0..<1000 {
    m.set(i * 31 + 7, i)
  }
  b.bench(fn() {
    let mut sum = 0
    for i in 0..<1000 {
      match m.get(i * 31 + 7) {
        Some(v) => sum += v
        None => ()
      }
    }
    b.keep(sum)
  })
}

///|
test "bench_index_map_each_1000" (b : @bench.T) {
  let m : @index_map.IndexMap[Int32, Int32] = IndexMap([], capacity=1000)
  for i in 0..<1000 {
    ignore(m.set(i * 31 + 7, i))
  }
  b.bench(fn() {
    let mut sum = 0
    m.each((k, v) => sum += k + v)
    b.keep(sum)
  })
}

///|
test "bench_core_map_each_1000" (b : @bench.T) {
  let m : Map[Int32, Int32] = Map([], capacity=1000)
  for i in 0..<1000 {
    m.set(i * 31 + 7, i)
  }
  b.bench(fn() {
    let mut sum = 0
    m.each((k, v) => sum += k + v)
    b.keep(sum)
  })
}

///|
test "bench_index_map_iter_1000" (b : @bench.T) {
  let m : @index_map.IndexMap[Int32, Int32] = IndexMap([], capacity=1000)
  for i in 0..<1000 {
    ignore(m.set(i * 31 + 7, i))
  }
  b.bench(fn() {
    let mut sum = 0
    for kv in m.iter() {
      sum += kv.0 + kv.1
    }
    b.keep(sum)
  })
}

///|
test "bench_core_map_iter_1000" (b : @bench.T) {
  let m : Map[Int32, Int32] = Map([], capacity=1000)
  for i in 0..<1000 {
    m.set(i * 31 + 7, i)
  }
  b.bench(fn() {
    let mut sum = 0
    for kv in m.iter() {
      sum += kv.0 + kv.1
    }
    b.keep(sum)
  })
}

///|
test "bench_index_map_get_index_1000" (b : @bench.T) {
  let m : @index_map.IndexMap[Int32, Int32] = IndexMap([], capacity=1000)
  for i in 0..<1000 {
    ignore(m.set(i * 31 + 7, i))
  }
  b.bench(fn() {
    let mut sum = 0
    for i in 0..<1000 {
      match m.get_index(i) {
        Some((k, v)) => sum += k + v
        None => ()
      }
    }
    b.keep(sum)
  })
}

///|
test "bench_index_map_swap_remove_500" (b : @bench.T) {
  let base : Array[(Int32, Int32)] = Array::makei(1000, i => (i * 31 + 7, i))
  b.bench(fn() {
    let m : @index_map.IndexMap[Int32, Int32] = IndexMap(base)
    let mut sum = 0
    for i in 0..<500 {
      match m.swap_remove(i * 31 + 7) {
        Some(v) => sum += v
        None => ()
      }
    }
    b.keep(sum)
  })
}

///|
test "bench_core_map_remove_500" (b : @bench.T) {
  let base : Array[(Int32, Int32)] = Array::makei(1000, i => (i * 31 + 7, i))
  b.bench(fn() {
    let m : Map[Int32, Int32] = Map(base)
    let mut sum = 0
    for i in 0..<500 {
      match m.get(i * 31 + 7) {
        Some(v) => {
          m.remove(i * 31 + 7)
          sum += v
        }
        None => ()
      }
    }
    b.keep(sum)
  })
}
