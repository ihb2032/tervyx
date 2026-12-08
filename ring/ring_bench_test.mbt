///|
test "bench_ring_buf_sliding_window_1000" (b : @bench.T) {
  let rb : @ring.RingBuf[Int32] = RingBuf(64)
  b.bench(fn() {
    rb.clear()
    let mut sum = 0
    for i in 0..<1000 {
      match rb.push_overwrite(i) {
        Some(v) => sum += v
        None => ()
      }
    }
    b.keep(sum)
  })
}

///|
test "bench_core_deque_sliding_window_1000" (b : @bench.T) {
  let dq : @deque.Deque[Int32] = Deque([], capacity=64)
  b.bench(fn() {
    dq.clear()
    let mut sum = 0
    for i in 0..<1000 {
      if dq.length() == 64 {
        match dq.pop_front() {
          Some(v) => sum += v
          None => ()
        }
      }
      dq.push_back(i)
    }
    b.keep(sum)
  })
}

///|
test "bench_ring_buf_push_pop_1000" (b : @bench.T) {
  let rb : @ring.RingBuf[Int32] = RingBuf(64)
  for i in 0..<32 {
    ignore(rb.try_push_back(i))
  }
  b.bench(fn() {
    let mut sum = 0
    for i in 0..<1000 {
      ignore(rb.try_push_back(i))
      match rb.pop_front() {
        Some(v) => sum += v
        None => ()
      }
    }
    b.keep(sum)
  })
}

///|
test "bench_core_deque_push_pop_1000" (b : @bench.T) {
  let dq : @deque.Deque[Int32] = Deque([], capacity=64)
  for i in 0..<32 {
    dq.push_back(i)
  }
  b.bench(fn() {
    let mut sum = 0
    for i in 0..<1000 {
      dq.push_back(i)
      match dq.pop_front() {
        Some(v) => sum += v
        None => ()
      }
    }
    b.keep(sum)
  })
}

///|
test "bench_ring_buf_random_get_1000" (b : @bench.T) {
  let rb : @ring.RingBuf[Int32] = RingBuf(256)
  for i in 0..<400 {
    ignore(rb.push_overwrite(i))
  }
  b.bench(fn() {
    let mut sum = 0
    let mut idx = 17
    for _ in 0..<1000 {
      match rb.get(idx) {
        Some(v) => sum += v
        None => ()
      }
      idx = (idx * 73 + 41) & 255
    }
    b.keep(sum)
  })
}

///|
test "bench_core_deque_random_get_1000" (b : @bench.T) {
  let dq : @deque.Deque[Int32] = Deque([], capacity=256)
  for i in 0..<400 {
    if dq.length() == 256 {
      ignore(dq.pop_front())
    }
    dq.push_back(i)
  }
  b.bench(fn() {
    let mut sum = 0
    let mut idx = 17
    for _ in 0..<1000 {
      match dq.get(idx) {
        Some(v) => sum += v
        None => ()
      }
      idx = (idx * 73 + 41) & 255
    }
    b.keep(sum)
  })
}

///|
test "bench_ring_buf_append_to_256" (b : @bench.T) {
  let rb : @ring.RingBuf[Int32] = RingBuf(256)
  for i in 0..<400 {
    ignore(rb.push_overwrite(i))
  }
  let dst : Array[Int32] = Array(capacity=256)
  b.bench(fn() {
    dst.clear()
    rb.append_to(dst)
    b.keep(dst.length())
  })
}

///|
test "bench_core_deque_to_array_256" (b : @bench.T) {
  let dq : @deque.Deque[Int32] = Deque([], capacity=256)
  for i in 0..<400 {
    if dq.length() == 256 {
      ignore(dq.pop_front())
    }
    dq.push_back(i)
  }
  b.bench(fn() {
    let out = dq.to_array()
    b.keep(out.length())
  })
}

///|
test "bench_ring_buf_each_256" (b : @bench.T) {
  let rb : @ring.RingBuf[Int32] = RingBuf(256)
  for i in 0..<400 {
    ignore(rb.push_overwrite(i))
  }
  b.bench(fn() {
    let mut sum = 0
    rb.each(fn(v) { sum += v })
    b.keep(sum)
  })
}

///|
test "bench_core_deque_each_256" (b : @bench.T) {
  let dq : @deque.Deque[Int32] = Deque([], capacity=256)
  for i in 0..<400 {
    if dq.length() == 256 {
      ignore(dq.pop_front())
    }
    dq.push_back(i)
  }
  b.bench(fn() {
    let mut sum = 0
    dq.each(fn(v) { sum += v })
    b.keep(sum)
  })
}
