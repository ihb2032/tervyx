///|
test "bench_dary_heap_build_1000" (b : @bench.T) {
  let input : Array[Int32] = Array::makei(1000, i => {
    (i * 1664525 + 1013904223) & 0x7FFF
  })
  b.bench(fn() {
    let h = @heap.DaryHeap(input)
    b.keep(h.peek())
  })
}

///|
test "bench_core_pq_build_1000" (b : @bench.T) {
  let input : Array[Int32] = Array::makei(1000, i => {
    (i * 1664525 + 1013904223) & 0x7FFF
  })
  b.bench(fn() {
    let pq = @priority_queue.PriorityQueue(input)
    b.keep(pq.peek())
  })
}

///|
test "bench_dary_heap_push_pop_1000" (b : @bench.T) {
  let input : Array[Int32] = Array::makei(1000, i => {
    (i * 1664525 + 1013904223) & 0x7FFF
  })
  b.bench(fn() {
    let h : @heap.DaryHeap[Int32] = DaryHeap([], capacity=1000)
    for x in input {
      h.push(x)
    }
    let mut sum = 0
    while h.pop() is Some(v) {
      sum += v
    }
    b.keep(sum)
  })
}

///|
test "bench_core_pq_push_pop_1000" (b : @bench.T) {
  let input : Array[Int32] = Array::makei(1000, i => {
    (i * 1664525 + 1013904223) & 0x7FFF
  })
  b.bench(fn() {
    let pq : @priority_queue.PriorityQueue[Int32] = PriorityQueue([])
    for x in input {
      pq.push(x)
    }
    let mut sum = 0
    while pq.pop() is Some(v) {
      sum += v
    }
    b.keep(sum)
  })
}

///|
test "bench_dary_heap_push_pop_fused_1000" (b : @bench.T) {
  let init : Array[Int32] = Array::makei(256, i => {
    (i * 1103515245 + 12345) & 0x7FFF
  })
  let h = @heap.DaryHeap(init)
  b.bench(fn() {
    let mut sum = 0
    let mut x : UInt32 = 17U
    for _ in 0..<1000 {
      let v = (x & 0x7FFFU).reinterpret_as_int()
      sum += h.push_pop(v)
      x = x * 1664525U + 1013904223U
    }
    b.keep(sum)
  })
}

///|
test "bench_core_pq_push_then_pop_1000" (b : @bench.T) {
  let init : Array[Int32] = Array::makei(256, i => {
    (i * 1103515245 + 12345) & 0x7FFF
  })
  let pq = @priority_queue.PriorityQueue(init)
  b.bench(fn() {
    let mut sum = 0
    let mut x : UInt32 = 17U
    for _ in 0..<1000 {
      let v = (x & 0x7FFFU).reinterpret_as_int()
      pq.push(v)
      match pq.pop() {
        Some(top) => sum += top
        None => ()
      }
      x = x * 1664525U + 1013904223U
    }
    b.keep(sum)
  })
}

///|
test "bench_dary_heap_drain_sorted_1000" (b : @bench.T) {
  let input : Array[Int32] = Array::makei(1000, i => {
    (i * 1664525 + 1013904223) & 0x7FFF
  })
  let dst : Array[Int32] = Array(capacity=1000)
  b.bench(fn() {
    dst.clear()
    let h = @heap.DaryHeap(input)
    h.drain_sorted_into(dst)
    b.keep(dst.length())
  })
}
