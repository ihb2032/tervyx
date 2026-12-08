///|
test "bench_s3_fifo_hit_1000" (b : @bench.T) {
  let c : @cache.S3FifoCache[Int32, Int32] = S3FifoCache(256)
  for i in 0..<256 {
    ignore(c.set(i, i * 3))
  }
  // Warm hot entries to saturated 2-bit frequency.
  for _ in 0..<3 {
    for i in 0..<256 {
      ignore(c.get(i))
    }
  }
  b.bench(fn() {
    let mut sum = 0
    let mut x : UInt32 = 17U
    for _ in 0..<1000 {
      let k = (x & 255U).reinterpret_as_int()
      match c.get(k) {
        Some(v) => sum += v
        None => ()
      }
      x = x * 1664525U + 1013904223U
    }
    b.keep(sum)
  })
}

///|
test "bench_s3_fifo_peek_1000" (b : @bench.T) {
  let c : @cache.S3FifoCache[Int32, Int32] = S3FifoCache(256)
  for i in 0..<256 {
    ignore(c.set(i, i * 3))
  }
  b.bench(fn() {
    let mut sum = 0
    let mut x : UInt32 = 17U
    for _ in 0..<1000 {
      let k = (x & 255U).reinterpret_as_int()
      match c.peek(k) {
        Some(v) => sum += v
        None => ()
      }
      x = x * 1664525U + 1013904223U
    }
    b.keep(sum)
  })
}

///|
test "bench_s3_fifo_scan_evict_churn_1000" (b : @bench.T) {
  // Steady-state one-hit scan eviction churn (filters through Small + Ghost).
  let c : @cache.S3FifoCache[Int32, Int32] = S3FifoCache(256)
  for i in 0..<256 {
    ignore(c.set(i, i))
  }
  b.bench(fn() {
    let mut evicted = 0
    for i in 0..<1000 {
      match c.set_evicting(i + 1000, i) {
        Some((_, v)) => evicted += v
        None => ()
      }
    }
    b.keep(evicted)
  })
}

///|
test "bench_s3_fifo_mixed_hot_and_scan_1000" (b : @bench.T) {
  // 80% hot working set (128 keys) + 20% one-hit scan keys.
  let c : @cache.S3FifoCache[Int32, Int32] = S3FifoCache(256)
  for i in 0..<256 {
    ignore(c.set(i, i))
  }
  for i in 0..<128 {
    ignore(c.get(i))
  }
  let mut scan_id = 10000
  b.bench(fn() {
    let mut sum = 0
    let mut x : UInt32 = 29U
    for step in 0..<1000 {
      if step % 5 == 0 {
        scan_id += 1
        ignore(c.set(scan_id, scan_id))
      } else {
        let k = (x & 127U).reinterpret_as_int()
        match c.get(k) {
          Some(v) => sum += v
          None => ignore(c.set(k, k))
        }
      }
      x = x * 1664525U + 1013904223U
    }
    b.keep(sum)
  })
}

///|
test "bench_lru_mixed_hot_and_scan_1000" (b : @bench.T) {
  let c : @cache.LruCache[Int32, Int32] = LruCache(256)
  for i in 0..<256 {
    ignore(c.set(i, i))
  }
  for i in 0..<128 {
    ignore(c.get(i))
  }
  let mut scan_id = 10000
  b.bench(fn() {
    let mut sum = 0
    let mut x : UInt32 = 29U
    for step in 0..<1000 {
      if step % 5 == 0 {
        scan_id += 1
        ignore(c.set(scan_id, scan_id))
      } else {
        let k = (x & 127U).reinterpret_as_int()
        match c.get(k) {
          Some(v) => sum += v
          None => ignore(c.set(k, k))
        }
      }
      x = x * 1664525U + 1013904223U
    }
    b.keep(sum)
  })
}
