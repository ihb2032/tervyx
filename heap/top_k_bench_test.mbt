///|
fn bench_topk_data(n : Int32) -> Array[Int32] {
  let xs : Array[Int32] = Array(capacity=n)
  let mut s = 0x1357_9BDF
  for _ in 0..<n {
    s = s * 1664525 + 1013904223
    xs.push((s >> 1) & 0x3FFF_FFFF)
  }
  xs
}

///|
test "bench_top_k_largest_16_of_10000" (b : @bench.T) {
  let xs = bench_topk_data(10000)
  let out : Array[Int32] = Array(capacity=16)
  b.bench(fn() {
    out.clear()
    let top = @heap.TopK::largest(16, values=xs)
    top.drain_sorted_into(out)
    b.keep(out.length())
  })
}

///|
test "bench_array_sort_top_16_of_10000" (b : @bench.T) {
  let xs = bench_topk_data(10000)
  let out : Array[Int32] = Array(capacity=16)
  b.bench(fn() {
    out.clear()
    let copy = xs.copy()
    copy.sort()
    let n = copy.length()
    for i in 0..<16 {
      out.push(copy[n - 1 - i])
    }
    b.keep(out.length())
  })
}

///|
test "bench_top_k_largest_64_of_10000" (b : @bench.T) {
  let xs = bench_topk_data(10000)
  let out : Array[Int32] = Array(capacity=64)
  b.bench(fn() {
    out.clear()
    let top = @heap.TopK::largest(64, values=xs)
    top.drain_sorted_into(out)
    b.keep(out.length())
  })
}

///|
test "bench_core_pq_top_64_of_10000" (b : @bench.T) {
  let xs = bench_topk_data(10000)
  let out : Array[Int32] = Array(capacity=64)
  b.bench(fn() {
    out.clear()
    let pq : @priority_queue.PriorityQueue[Int32] = PriorityQueue([])
    // core/priority_queue is a max-heap; store negated values to emulate min-heap threshold
    for i in 0..<xs.length() {
      let neg = -xs.unsafe_get(i)
      if pq.length() < 64 {
        pq.push(neg)
      } else if pq.peek() is Some(worst_neg) && neg < worst_neg {
        ignore(pq.pop())
        pq.push(neg)
      }
    }
    while pq.pop() is Some(neg) {
      out.push(-neg)
    }
    b.keep(out.length())
  })
}

///|
test "bench_top_k_smallest_16_of_10000" (b : @bench.T) {
  let xs = bench_topk_data(10000)
  let out : Array[Int32] = Array(capacity=16)
  b.bench(fn() {
    out.clear()
    let bot = @heap.TopK::smallest(16, values=xs)
    bot.drain_sorted_into(out)
    b.keep(out.length())
  })
}

///|
test "bench_top_k_offer_streaming_10000" (b : @bench.T) {
  let xs = bench_topk_data(10000)
  let top : @heap.TopK[Int32] = @heap.TopK::largest(16)
  b.bench(fn() {
    top.clear()
    for i in 0..<xs.length() {
      ignore(top.offer(xs.unsafe_get(i)))
    }
    b.keep(top.peek_threshold())
  })
}
