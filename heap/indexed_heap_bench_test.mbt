///|
#derive(Eq)
priv struct LazyNode {
  neg_dist : Int32
  node : Int32
}

///|
impl Compare for LazyNode with fn compare(self, other) {
  // core/priority_queue is a max-heap, so larger neg_dist == smaller dist.
  self.neg_dist.compare(other.neg_dist)
}

///|
test "bench_indexed_heap_decrease_priority_1000" (b : @bench.T) {
  let pq : @heap.IndexedHeap[Int32, Int32] = IndexedHeap([], capacity=256)
  for i in 0..<256 {
    ignore(pq.set(i, 1000000 + i))
  }
  let mut cur = 999000
  b.bench(fn() {
    let mut updated = 0
    for i in 0..<1000 {
      cur -= 1
      if pq.decrease_priority(i & 255, cur) {
        updated += 1
      }
    }
    b.keep(updated)
  })
}

///|
test "bench_indexed_heap_dijkstra_v256_e2048" (b : @bench.T) {
  // Deterministic dense-ish directed graph: 256 vertices, 8 outgoing edges each (2048 edges).
  let n = 256
  let deg = 8
  let adj_to : FixedArray[Int32] = FixedArray::make(n * deg, 0)
  let adj_w : FixedArray[Int32] = FixedArray::make(n * deg, 0)
  let mut rng : UInt32 = 0x1234_5679U
  for u in 0..<n {
    for e in 0..<deg {
      rng = rng * 1664525U + 1013904223U
      let v = (rng >> 16).reinterpret_as_int() & 255
      let w = ((rng >> 8).reinterpret_as_int() & 63) + 1
      adj_to[u * deg + e] = v
      adj_w[u * deg + e] = w
    }
  }
  let inf = 1000000000
  let dist : FixedArray[Int32] = FixedArray::make(n, inf)
  b.bench(fn() {
    dist.fill(inf)
    let pq : @heap.IndexedHeap[Int32, Int32] = IndexedHeap([], capacity=n)
    dist[0] = 0
    ignore(pq.set(0, 0))
    while pq.pop() is Some((u, d)) {
      let base = u * deg
      for e in 0..<deg {
        let v = adj_to[base + e]
        let nd = d + adj_w[base + e]
        if nd < dist[v] {
          dist[v] = nd
          ignore(pq.set(v, nd))
        }
      }
    }
    b.keep(dist[255])
  })
}

///|
test "bench_core_pq_lazy_dijkstra_v256_e2048" (b : @bench.T) {
  let n = 256
  let deg = 8
  let adj_to : FixedArray[Int32] = FixedArray::make(n * deg, 0)
  let adj_w : FixedArray[Int32] = FixedArray::make(n * deg, 0)
  let mut rng : UInt32 = 0x1234_5679U
  for u in 0..<n {
    for e in 0..<deg {
      rng = rng * 1664525U + 1013904223U
      let v = (rng >> 16).reinterpret_as_int() & 255
      let w = ((rng >> 8).reinterpret_as_int() & 63) + 1
      adj_to[u * deg + e] = v
      adj_w[u * deg + e] = w
    }
  }
  let inf = 1000000000
  let dist : FixedArray[Int32] = FixedArray::make(n, inf)
  b.bench(fn() {
    dist.fill(inf)
    let pq : @priority_queue.PriorityQueue[LazyNode] = PriorityQueue([])
    dist[0] = 0
    pq.push({ neg_dist: 0, node: 0, })
    while pq.pop() is Some(top) {
      let d = -top.neg_dist
      let u = top.node
      if d > dist[u] {
        continue
      }
      let base = u * deg
      for e in 0..<deg {
        let v = adj_to[base + e]
        let nd = d + adj_w[base + e]
        if nd < dist[v] {
          dist[v] = nd
          pq.push({ neg_dist: -nd, node: v, })
        }
      }
    }
    b.keep(dist[255])
  })
}

///|
test "bench_indexed_heap_set_pop_1000" (b : @bench.T) {
  let input : Array[Int32] = Array::makei(1000, i => {
    (i * 1664525 + 1013904223) & 0x7FFF
  })
  b.bench(fn() {
    let pq : @heap.IndexedHeap[Int32, Int32] = IndexedHeap([], capacity=1000)
    for i in 0..<1000 {
      ignore(pq.set(i, input[i]))
    }
    let mut sum = 0
    while pq.pop() is Some((_, p)) {
      sum += p
    }
    b.keep(sum)
  })
}
