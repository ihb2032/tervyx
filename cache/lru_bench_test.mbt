///|
test "bench_lru_cache_hit_1000" (b : @bench.T) {
  let lru : @cache.LruCache[Int32, Int32] = LruCache(256)
  for i in 0..<256 {
    ignore(lru.set(i, i * 3))
  }
  b.bench(fn() {
    let mut sum = 0
    let mut x : UInt32 = 17U
    for _ in 0..<1000 {
      let k = (x & 255U).reinterpret_as_int()
      match lru.get(k) {
        Some(v) => sum += v
        None => ()
      }
      x = x * 1664525U + 1013904223U
    }
    b.keep(sum)
  })
}

///|
test "bench_core_map_lru_sim_hit_1000" (b : @bench.T) {
  // Ordered core/Map simulating LRU promotion by remove + re-insert on hit.
  let m : Map[Int32, Int32] = Map([], capacity=256)
  for i in 0..<256 {
    m.set(i, i * 3)
  }
  b.bench(fn() {
    let mut sum = 0
    let mut x : UInt32 = 17U
    for _ in 0..<1000 {
      let k = (x & 255U).reinterpret_as_int()
      match m.get(k) {
        Some(v) => {
          m.remove(k)
          m.set(k, v)
          sum += v
        }
        None => ()
      }
      x = x * 1664525U + 1013904223U
    }
    b.keep(sum)
  })
}

///|
test "bench_lru_cache_peek_1000" (b : @bench.T) {
  let lru : @cache.LruCache[Int32, Int32] = LruCache(256)
  for i in 0..<256 {
    ignore(lru.set(i, i * 3))
  }
  b.bench(fn() {
    let mut sum = 0
    let mut x : UInt32 = 17U
    for _ in 0..<1000 {
      let k = (x & 255U).reinterpret_as_int()
      match lru.peek(k) {
        Some(v) => sum += v
        None => ()
      }
      x = x * 1664525U + 1013904223U
    }
    b.keep(sum)
  })
}

///|
test "bench_core_map_lookup_1000" (b : @bench.T) {
  let m : Map[Int32, Int32] = Map([], capacity=256)
  for i in 0..<256 {
    m.set(i, i * 3)
  }
  b.bench(fn() {
    let mut sum = 0
    let mut x : UInt32 = 17U
    for _ in 0..<1000 {
      let k = (x & 255U).reinterpret_as_int()
      match m.get(k) {
        Some(v) => sum += v
        None => ()
      }
      x = x * 1664525U + 1013904223U
    }
    b.keep(sum)
  })
}

///|
test "bench_lru_cache_evict_churn_1000" (b : @bench.T) {
  let lru : @cache.LruCache[Int32, Int32] = LruCache(256)
  for i in 0..<256 {
    ignore(lru.set(i, i))
  }
  b.bench(fn() {
    let mut evicted = 0
    for i in 0..<1000 {
      match lru.set_evicting(i + 1000, i) {
        Some((_, v)) => evicted += v
        None => ()
      }
    }
    b.keep(evicted)
  })
}

///|
test "bench_core_map_lru_evict_churn_1000" (b : @bench.T) {
  let m : Map[Int32, Int32] = Map([], capacity=256)
  for i in 0..<256 {
    m.set(i, i)
  }
  b.bench(fn() {
    let mut evicted = 0
    for i in 0..<1000 {
      let k = i + 1000
      if m.contains(k) {
        m.remove(k)
      } else if m.length() == 256 {
        match m.iter().next() {
          Some((old_k, old_v)) => {
            m.remove(old_k)
            evicted += old_v
          }
          None => ()
        }
      }
      m.set(k, i)
    }
    b.keep(evicted)
  })
}
