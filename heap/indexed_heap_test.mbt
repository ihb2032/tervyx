///|
#derive(Eq, Debug)
priv struct HeapCollideKey {
  id : Int32
}

///|
impl Hash for HeapCollideKey with fn hash_combine(_self, hasher) {
  hasher.combine_int(99)
}

///|
test "indexed_heap_empty_default_and_constructors" {
  let empty : @heap.IndexedHeap[String, Int32] = Default::default()
  assert_eq(empty.length(), 0)
  assert_true(empty.is_empty())
  assert_eq(empty.capacity(), 0)
  assert_eq(empty.contains("a"), false)
  assert_eq(empty.get_priority("a"), None)
  assert_eq(empty.peek(), None)
  assert_eq(empty.pop(), None)
  assert_eq(empty.remove("a"), None)
  assert_eq(empty.decrease_priority("a", 1), false)
  assert_eq(empty.increase_priority("a", 1), false)
  empty.change_priority("a", _ => None)
  assert_true(empty.is_empty())
  empty.clear()
  empty.reserve(0)
  empty.reserve(-5)
  empty.shrink_to_fit()
  let out : Array[(String, Int32)] = []
  empty.append_to(out)
  empty.drain_into(out)
  empty.drain_sorted_into(out)
  assert_eq(out, [])
  assert_eq(empty.to_array(), [])
  assert_eq(empty.iter().collect(), [])
  assert_eq(empty.iter2().iter().collect(), [])
  assert_eq(empty.keys().collect(), [])
  assert_eq(empty.priorities().collect(), [])
  let mut visited = 0
  empty.each((_, _) => visited += 1)
  assert_eq(visited, 0)
  debug_inspect(empty, content="<IndexedHeap: []>")

  // from_array alias with duplicate keys & explicit capacity, from_iter, Eq
  let h1 : @heap.IndexedHeap[String, Int32] = @heap.IndexedHeap::from_array(
    [("a", 10), ("b", 5), ("a", 3), ("c", 8)],
    capacity=16,
  )
  assert_eq(h1.length(), 3)
  assert_true(h1.capacity() >= 32)
  assert_eq(h1.peek(), Some(("a", 3)))
  let h2 = @heap.IndexedHeap::from_iter([("c", 8), ("a", 3), ("b", 5)].iter())
  assert_eq(h1, h2)
  ignore(h2.set("b", 99))
  assert_true(h1 != h2)
  ignore(h2.remove("b"))
  ignore(h2.set("z", 5))
  assert_true(h1 != h2)
  ignore(h2.set("extra", 1))
  assert_true(h1 != h2)
}

///|
test "indexed_heap_priority_transitions_remove_and_all_4_lanes" {
  let pq : @heap.IndexedHeap[String, Int32] = IndexedHeap([])
  assert_eq(pq.set("a", 10), None)
  assert_eq(pq.set("b", 20), None)
  assert_eq(pq.set("c", 30), None)
  assert_eq(pq.set("d", 40), None)
  assert_eq(pq.set("e", 50), None)
  assert_eq(pq.get_priority("c"), Some(30))
  assert_true(pq.contains("e"))
  // set equal, smaller, larger
  assert_eq(pq.set("c", 30), Some(30))
  assert_eq(pq.set("e", 5), Some(50))
  assert_eq(pq.peek(), Some(("e", 5)))
  assert_eq(pq.set("e", 60), Some(5))
  assert_eq(pq.peek(), Some(("a", 10)))

  // decrease_priority & increase_priority (true, false on non-monotonic, false on absent)
  assert_true(pq.decrease_priority("d", 2))
  assert_eq(pq.peek(), Some(("d", 2)))
  assert_eq(pq.decrease_priority("d", 2), false)
  assert_eq(pq.decrease_priority("d", 9), false)
  assert_eq(pq.decrease_priority("missing", 1), false)
  assert_true(pq.increase_priority("d", 70))
  assert_eq(pq.peek(), Some(("a", 10)))
  assert_eq(pq.increase_priority("d", 70), false)
  assert_eq(pq.increase_priority("d", 1), false)
  assert_eq(pq.increase_priority("missing", 100), false)

  // change_priority covering all transitions
  pq.change_priority("absent", _ => None)
  pq.change_priority("f", _ => Some(15))
  pq.change_priority("f", cur => Some(cur.unwrap_or(0) - 10)) // decrease
  assert_eq(pq.peek(), Some(("f", 5)))
  pq.change_priority("f", cur => Some(cur.unwrap_or(0) + 100)) // increase
  assert_eq(pq.get_priority("f"), Some(105))
  pq.change_priority("f", cur => cur) // equal
  pq.change_priority("f", _ => None) // remove
  assert_eq(pq.contains("f"), false)

  // Exercise remove() where replacement sifts UP (removing deep high-priority
  // node when last element has small priority) AND where replacement sifts DOWN.
  let up : @heap.IndexedHeap[Int32, Int32] = IndexedHeap([])
  // Build 2-level heap: root 0(pri 0), children 1..4(pri 50..53),
  // child of 1 at pos 5(pri 100), ..., last at pos 6(pri 10) under parent 1?
  // Put pri 20 at root, children 1(pri 100), 2(pri 100), 3(pri 100), 4(pri 30),
  // children of 1 at pos 5(pri 200), 6(pri 200), ..., pos 17 under node 4(pri 40):
  // Removing pos 5 (parent=1, pri 100) replaces with last (pos 17, pri 40 < 100) -> sifts UP!
  ignore(up.set(0, 20))
  ignore(up.set(1, 100))
  ignore(up.set(2, 100))
  ignore(up.set(3, 100))
  ignore(up.set(4, 30))
  for i in 5..<17 {
    ignore(up.set(i, 200 + i))
  }
  ignore(up.set(17, 40))
  assert_eq(up.remove(5), Some(205))
  assert_eq(up.remove(0), Some(20))
  assert_eq(up.remove(999), None)

  // Exercise all 4 tournament sibling lanes (p0, p1, p2, p3 winning in sift_down)
  for winner in 0..<4 {
    let t : @heap.IndexedHeap[Int32, Int32] = IndexedHeap([])
    ignore(t.set(0, 1))
    for lane in 0..<4 {
      ignore(t.set(lane + 1, if lane == winner { 10 } else { 50 + lane }))
    }
    ignore(t.set(5, 100))
    assert_eq(t.pop(), Some((0, 1)))
    assert_eq(t.peek(), Some((winner + 1, 10)))
  }

  // Iterators, each, append_to, drain_into, drain_sorted_into, reserve, shrink_to_fit
  let exp = @heap.IndexedHeap([("x", 3), ("y", 1), ("z", 2)])
  assert_eq(exp.iter().collect().length(), 3)
  assert_eq(exp.iter2().iter().collect().length(), 3)
  assert_eq(exp.keys().collect().length(), 3)
  assert_eq(exp.priorities().collect().length(), 3)
  let mut psum = 0
  exp.each((_, p) => psum += p)
  assert_eq(psum, 6)
  let app : Array[(String, Int32)] = []
  exp.append_to(app)
  assert_eq(app.length(), 3)

  exp.reserve(64)
  assert_true(exp.capacity() >= 128)
  exp.shrink_to_fit()
  assert_eq(exp.capacity(), 16)
  exp.shrink_to_fit() // already tight -> no-op

  let sorted : Array[(String, Int32)] = []
  exp.drain_sorted_into(sorted)
  assert_eq(sorted, [("y", 1), ("z", 2), ("x", 3)])
  assert_true(exp.is_empty())
  exp.shrink_to_fit()
  assert_eq(exp.capacity(), 0)

  let d2 = @heap.IndexedHeap([("m", 2), ("n", 1)])
  let drained : Array[(String, Int32)] = []
  d2.drain_into(drained)
  assert_eq(drained.length(), 2)
  assert_true(d2.is_empty())
}

///|
test "indexed_heap_dijkstra_matches_bellman_ford" {
  let n = 40
  let deg = 5
  let adj_to : FixedArray[Int32] = FixedArray::make(n * deg, 0)
  let adj_w : FixedArray[Int32] = FixedArray::make(n * deg, 0)
  let mut rng : UInt32 = 0x2026_0042U
  for u in 0..<n {
    for e in 0..<deg {
      rng = rng * 1664525U + 1013904223U
      adj_to[u * deg + e] = ((rng >> 16).reinterpret_as_int() & 0x7FFF) % n
      adj_w[u * deg + e] = ((rng >> 8).reinterpret_as_int() & 31) + 1
    }
  }
  let inf = 1000000000
  // Exact Bellman-Ford reference
  let bf : FixedArray[Int32] = FixedArray::make(n, inf)
  bf[0] = 0
  for _ in 0..<(n - 1) {
    for u in 0..<n {
      if bf[u] < inf {
        for e in 0..<deg {
          let v = adj_to[u * deg + e]
          let nd = bf[u] + adj_w[u * deg + e]
          if nd < bf[v] {
            bf[v] = nd
          }
        }
      }
    }
  }
  // IndexedHeap Dijkstra
  let dij : FixedArray[Int32] = FixedArray::make(n, inf)
  let pq : @heap.IndexedHeap[Int32, Int32] = IndexedHeap([], capacity=n)
  dij[0] = 0
  ignore(pq.set(0, 0))
  while pq.pop() is Some((u, d)) {
    assert_eq(d, dij[u])
    for e in 0..<deg {
      let v = adj_to[u * deg + e]
      let nd = d + adj_w[u * deg + e]
      if nd < dij[v] {
        dij[v] = nd
        ignore(pq.set(v, nd))
      }
    }
  }
  for i in 0..<n {
    assert_eq(dij[i], bf[i])
  }
}

///|
test "indexed_heap_heavy_hash_collisions" {
  let pq : @heap.IndexedHeap[HeapCollideKey, Int32] = IndexedHeap([])
  for i in 0..<10 {
    assert_eq(pq.set({ id: i, }, (10 - i) * 5), None)
  }
  for i in 0..<10 {
    assert_true(pq.contains({ id: i, }))
    assert_eq(pq.get_priority({ id: i, }), Some((10 - i) * 5))
  }
  assert_eq(pq.contains({ id: 99, }), false)
  assert_eq(pq.get_priority({ id: 99, }), None)
  assert_eq(pq.decrease_priority({ id: 99, }, 1), false)
  assert_eq(pq.increase_priority({ id: 99, }, 999), false)
  assert_eq(pq.remove({ id: 99, }), None)
  assert_true(pq.decrease_priority({ id: 3, }, 1))
  assert_true(pq.increase_priority({ id: 3, }, 90))
  assert_eq(pq.set({ id: 4, }, 2), Some(30))
  pq.change_priority({ id: 5, }, cur => Some(cur.unwrap_or(0) - 20))
  pq.change_priority({ id: 99, }, _ => None)
  assert_eq(pq.remove({ id: 2, }), Some(40))

  // Eq with heavy collisions (equal, unequal value, colliding missing key)
  let copy : @heap.IndexedHeap[HeapCollideKey, Int32] = IndexedHeap([])
  for pair in pq.iter() {
    ignore(copy.set(pair.0, pair.1))
  }
  assert_eq(pq, copy)
  ignore(copy.remove({ id: 0, }))
  ignore(copy.set({ id: 777, }, 50))
  assert_true(pq != copy)

  // Eq with non-colliding disjoint keys hits the empty home-bucket fast exit
  let d1 = @heap.IndexedHeap::from_array([(0, 10)])
  for k in 1..<=16 {
    let d2 = @heap.IndexedHeap::from_array([(k, 10)])
    assert_true(d1 != d2)
  }

  let mut prev = -1
  while pq.pop() is Some((_, p)) {
    assert_true(p >= prev)
    prev = p
  }
  assert_true(pq.is_empty())
}

///|
test "indexed_heap_differential_fuzz_10000_steps" {
  fn ref_find(xs : Array[(Int32, Int32)], k : Int32) -> Int32 {
    for i in 0..<xs.length() {
      if xs[i].0 == k {
        return i
      }
    }
    -1
  }

  fn ref_min_idx(xs : Array[(Int32, Int32)]) -> Int32 {
    let mut best = 0
    for i in 1..<xs.length() {
      if xs[i].1 < xs[best].1 {
        best = i
      }
    }
    best
  }

  let pq : @heap.IndexedHeap[Int32, Int32] = IndexedHeap([])
  let model : Array[(Int32, Int32)] = []
  let mut rng : UInt32 = 0xDEAD_BEEFU
  for step in 0..<10000 {
    rng = rng * 1664525U + 1013904223U
    let op = (rng >> 24).reinterpret_as_int() % 10
    let k = ((rng >> 12).reinterpret_as_int() & 0x7FFF) % 48
    let p = ((rng >> 4).reinterpret_as_int() & 0xFF) - 50
    if op < 3 {
      // set
      let idx = ref_find(model, k)
      let got = pq.set(k, p)
      if idx >= 0 {
        let old = model[idx].1
        model[idx] = (k, p)
        assert_eq(got, Some(old))
      } else {
        model.push((k, p))
        assert_eq(got, None)
      }
    } else if op == 3 {
      // decrease_priority
      let idx = ref_find(model, k)
      let got = pq.decrease_priority(k, p)
      if idx >= 0 && p < model[idx].1 {
        model[idx] = (k, p)
        assert_true(got)
      } else {
        assert_eq(got, false)
      }
    } else if op == 4 {
      // increase_priority
      let idx = ref_find(model, k)
      let got = pq.increase_priority(k, p)
      if idx >= 0 && p > model[idx].1 {
        model[idx] = (k, p)
        assert_true(got)
      } else {
        assert_eq(got, false)
      }
    } else if op == 5 {
      // pop
      match pq.pop() {
        Some((gk, gp)) => {
          assert_true(model.length() > 0)
          let min_p = model[ref_min_idx(model)].1
          assert_eq(gp, min_p)
          let idx = ref_find(model, gk)
          assert_true(idx >= 0)
          assert_eq(model[idx].1, gp)
          ignore(model.remove(idx))
        }
        None => assert_eq(model.length(), 0)
      }
    } else if op == 6 {
      // remove
      let idx = ref_find(model, k)
      let got = pq.remove(k)
      if idx >= 0 {
        let old = model.remove(idx).1
        assert_eq(got, Some(old))
      } else {
        assert_eq(got, None)
      }
    } else if op == 7 {
      // get_priority & peek
      let idx = ref_find(model, k)
      assert_eq(
        pq.get_priority(k),
        if idx >= 0 {
          Some(model[idx].1)
        } else {
          None
        },
      )
      match pq.peek() {
        Some((_, gp)) => assert_eq(gp, model[ref_min_idx(model)].1)
        None => assert_eq(model.length(), 0)
      }
    } else if op == 8 {
      // change_priority
      let idx = ref_find(model, k)
      if step % 2 == 0 {
        pq.change_priority(k, cur => Some(cur.unwrap_or(0) + p))
        if idx >= 0 {
          model[idx] = (k, model[idx].1 + p)
        } else {
          model.push((k, p))
        }
      } else {
        pq.change_priority(k, _ => None)
        if idx >= 0 {
          ignore(model.remove(idx))
        }
      }
    } else if step % 250 == 0 {
      pq.clear()
      model.clear()
    }
    assert_eq(pq.length(), model.length())
  }
  let drained : Array[(Int32, Int32)] = []
  pq.drain_sorted_into(drained)
  assert_eq(drained.length(), model.length())
  for i in 1..<drained.length() {
    assert_true(drained[i - 1].1 <= drained[i].1)
  }
}

///|
test "IndexedHeap re-entrant change_priority and dense drain_sorted_into" {
  let pq = @heap.IndexedHeap([(1, 10), (2, 20), (3, 30)])
  pq.change_priority(1, prev => {
    for i in 100..<140 {
      ignore(pq.set(i, i))
    }
    Some(prev.unwrap_or(0) - 5)
  })
  assert_eq(pq.get_priority(1), Some(5))
  pq.change_priority(2, _ => {
    ignore(pq.set(200, 1))
    None
  })
  assert_eq(pq.get_priority(2), None)
  pq.change_priority(4, _ => {
    ignore(pq.set(201, 2))
    Some(15)
  })
  assert_eq(pq.get_priority(4), Some(15))

  // Drain sorted covers full-quad, partial-quad, and single-element dense sifting.
  let out : Array[(Int32, Int32)] = []
  pq.drain_sorted_into(out)
  assert_true(pq.is_empty())
  assert_eq(out.length(), 45)
  for i in 1..<out.length() {
    assert_true(out[i - 1].1 <= out[i].1)
  }
  // Heap remains completely reusable after dense drain_sorted_into.
  assert_eq(pq.set(7, 70), None)
  assert_eq(pq.set(8, 30), None)
  assert_eq(pq.peek(), Some((8, 30)))
  let out2 : Array[(Int32, Int32)] = []
  pq.drain_sorted_into(out2)
  assert_eq(out2, [(8, 30), (7, 70)])
}
