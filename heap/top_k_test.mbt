///|
test "top_k_zero_one_and_empty_boundaries" {
  let z_lg : @heap.TopK[Int32] = @heap.TopK::largest(0)
  assert_eq(z_lg.capacity(), 0)
  assert_eq(z_lg.length(), 0)
  assert_true(z_lg.is_empty())
  assert_true(z_lg.is_full())
  assert_true(z_lg.is_largest())
  assert_eq(z_lg.peek_threshold(), None)
  assert_eq(z_lg.offer(42), false)
  z_lg.offer_all([1, 2, 3])
  z_lg.offer_iter([4, 5].iter())
  let other = @heap.TopK::largest(3, values=[1, 2, 3])
  z_lg.merge(other)
  assert_eq(z_lg.to_array(), [])
  assert_eq(z_lg.to_sorted_array(), [])
  let dst : Array[Int32] = [99]
  z_lg.append_to(dst)
  z_lg.drain_into(dst)
  z_lg.drain_sorted_into(dst)
  assert_eq(dst, [99])

  let z_sm : @heap.TopK[Int32] = @heap.TopK::smallest(-10)
  assert_eq(z_sm.capacity(), 0)
  assert_eq(z_sm.is_largest(), false)
  assert_eq(z_sm.offer(1), false)
  z_sm.offer_all([1, 2])
  z_sm.offer_iter([3].iter())
  assert_true(z_sm.is_empty())

  // k == 1 exercises heapify_min / heapify_max len < 2 early exits
  let one_lg = @heap.TopK::largest(1, values=[5, 2, 9, 9, 4])
  assert_eq(one_lg.length(), 1)
  assert_true(one_lg.is_full())
  assert_eq(one_lg.peek_threshold(), Some(9))
  assert_eq(one_lg.offer(9), false)
  assert_eq(one_lg.offer(12), true)
  assert_eq(one_lg.to_sorted_array(), [12])

  let one_sm = @heap.TopK::smallest(1, values=[5, 2, 9, 2, 4])
  assert_eq(one_sm.peek_threshold(), Some(2))
  assert_eq(one_sm.offer(2), false)
  assert_eq(one_sm.offer(1), true)
  assert_eq(one_sm.to_sorted_array(), [1])

  // Empty offer_all / merge / iter / each
  let empty_lg : @heap.TopK[Int32] = @heap.TopK::largest(4)
  empty_lg.offer_all([])
  empty_lg.merge(z_lg)
  let mut seen = 0
  empty_lg.each(_ => seen += 1)
  assert_eq(seen, 0)
  assert_eq(empty_lg.iter().collect(), [])
}

///|
test "top_k_largest_and_smallest_core_operations" {
  let lg : @heap.TopK[Int32] = @heap.TopK::largest(4)
  assert_true(lg.offer(10))
  assert_true(lg.offer(30))
  assert_true(lg.offer(20))
  assert_eq(lg.is_full(), false)
  assert_eq(lg.peek_threshold(), Some(10))
  // Partial fill via offer_all transitions into full steady state
  lg.offer_all([5, 40, 15, 35, 25, 10])
  assert_true(lg.is_full())
  assert_eq(lg.length(), 4)
  assert_eq(lg.peek_threshold(), Some(25))
  assert_eq(lg.offer(25), false)
  assert_eq(lg.offer(20), false)
  assert_eq(lg.offer(50), true)
  assert_eq(lg.to_sorted_array(), [50, 40, 35, 30])

  // Partial fill that does not reach capacity
  let partial_lg : @heap.TopK[Int32] = @heap.TopK::largest(5)
  partial_lg.offer_all([3, 1])
  assert_eq(partial_lg.length(), 2)
  assert_eq(partial_lg.to_sorted_array(), [3, 1])

  let sm : @heap.TopK[Int32] = @heap.TopK::smallest(4)
  assert_true(sm.offer(30))
  assert_true(sm.offer(10))
  assert_true(sm.offer(20))
  assert_eq(sm.peek_threshold(), Some(30))
  sm.offer_all([50, 5, 25, 15, 8, 30])
  assert_true(sm.is_full())
  assert_eq(sm.peek_threshold(), Some(15))
  assert_eq(sm.offer(15), false)
  assert_eq(sm.offer(99), false)
  assert_eq(sm.offer(2), true)
  assert_eq(sm.to_sorted_array(), [2, 5, 8, 10])

  let partial_sm : @heap.TopK[Int32] = @heap.TopK::smallest(5)
  partial_sm.offer_all([3, 7])
  assert_eq(partial_sm.length(), 2)
  assert_eq(partial_sm.to_sorted_array(), [3, 7])
}

///|
test "top_k_iter_from_iter_merge_and_drain" {
  let lg : @heap.TopK[Int32] = @heap.TopK::largest(5)
  lg.offer_iter([12, 3, 27, 8, 19, 31, 4, 25, 1, 29].iter())
  assert_eq(lg.to_sorted_array(), [31, 29, 27, 25, 19])

  let sm : @heap.TopK[Int32] = @heap.TopK::smallest(5)
  sm.offer_iter([12, 3, 27, 8, 19, 31, 4, 25, 1, 29].iter())
  assert_eq(sm.to_sorted_array(), [1, 3, 4, 8, 12])

  // Merge distinct selectors (partial -> full -> steady-state replacements)
  let a = @heap.TopK::largest(4, values=[10, 5])
  let b = @heap.TopK::largest(4, values=[20, 15, 3, 40, 25])
  a.merge(b)
  assert_eq(a.to_sorted_array(), [40, 25, 20, 15])
  // Self-merge is safe and preserves top-K semantics
  let self_m = @heap.TopK::largest(4, values=[7, 2])
  self_m.merge(self_m)
  assert_eq(self_m.to_sorted_array(), [7, 7, 2, 2])

  let sa = @heap.TopK::smallest(4, values=[20, 30])
  let sb = @heap.TopK::smallest(4, values=[10, 5, 40, 2, 15])
  sa.merge(sb)
  assert_eq(sa.to_sorted_array(), [2, 5, 10, 15])

  // each / iter / append_to / drain_into / drain_sorted_into with prefix in dst
  let visited : Array[Int32] = []
  a.each(x => visited.push(x))
  visited.sort()
  assert_eq(visited, [15, 20, 25, 40])
  let from_it = a.iter().collect()
  from_it.sort()
  assert_eq(from_it, [15, 20, 25, 40])

  let dst : Array[Int32] = [999, 888]
  a.drain_sorted_into(dst)
  assert_true(a.is_empty())
  assert_eq(dst, [999, 888, 40, 25, 20, 15])

  let sdst : Array[Int32] = [-1]
  sa.drain_sorted_into(sdst)
  assert_true(sa.is_empty())
  assert_eq(sdst, [-1, 2, 5, 10, 15])

  let raw : Array[Int32] = [0]
  b.drain_into(raw)
  assert_true(b.is_empty())
  assert_eq(raw.length(), 5)
  assert_eq(raw[0], 0)

  // clear resets length while keeping capacity & mode
  lg.clear()
  assert_true(lg.is_empty())
  assert_eq(lg.capacity(), 5)
  assert_true(lg.is_largest())
}

///|
test "top_k_all_four_tournament_lanes_min_and_max" {
  // Exercise every child lane (v0, v1, v2, v3) and partial leaf tail in both
  // sift_down_min (largest) and sift_down_max (smallest).
  let xs : Array[Int32] = []
  let mut s = 0x51A7_C0DE
  for _ in 0..<200 {
    s = s * 1664525 + 1013904223
    xs.push((s >> 8) & 0xFFFF)
  }
  for k in [6, 7, 8, 9, 17, 23] {
    let ref_desc = xs.copy()
    ref_desc.sort()
    ref_desc.rev_in_place()
    let expected_lg : Array[Int32] = []
    for i in 0..<k {
      expected_lg.push(ref_desc[i])
    }
    let lg = @heap.TopK::largest(k, values=xs)
    assert_eq(lg.to_sorted_array(), expected_lg)

    let ref_asc = xs.copy()
    ref_asc.sort()
    let expected_sm : Array[Int32] = []
    for i in 0..<k {
      expected_sm.push(ref_asc[i])
    }
    let sm = @heap.TopK::smallest(k, values=xs)
    assert_eq(sm.to_sorted_array(), expected_sm)
  }
}

///|
test "top_k_eq_and_debug" {
  let a = @heap.TopK::largest(3, values=[1, 5, 3, 9, 2, 7])
  let b = @heap.TopK::largest(3, values=[7, 2, 9, 1, 5, 3])
  assert_eq(a, b)

  let diff_cap = @heap.TopK::largest(4, values=[9, 7, 5])
  assert_true(a != diff_cap)

  let diff_mode = @heap.TopK::smallest(3, values=[9, 7, 5])
  assert_true(a != diff_mode)

  let diff_vals = @heap.TopK::largest(3, values=[1, 2, 3])
  assert_true(a != diff_vals)

  let tiny = @heap.TopK::largest(1, values=[42])
  debug_inspect(tiny, content="<TopK: [42]>")
}

///|
test "top_k_differential_fuzz_10000_steps" {
  let mut state = 0x2468_ACE1
  fn next_rng() -> Int32 {
    state = state * 1664525 + 1013904223
    (state >> 6) & 0x3FFF
  }

  for k in [0, 1, 2, 5, 16, 33] {
    let lg : @heap.TopK[Int32] = @heap.TopK::largest(k)
    let sm : @heap.TopK[Int32] = @heap.TopK::smallest(k)
    let all_seen : Array[Int32] = []
    for step in 0..<1500 {
      let op = step % 20
      if op == 19 {
        // Periodic merge from a small batch selector
        let batch : Array[Int32] = []
        let m = (next_rng() & 7) + 1
        for _ in 0..<m {
          let v = next_rng()
          batch.push(v)
          all_seen.push(v)
        }
        lg.merge(@heap.TopK::largest(k, values=batch))
        sm.merge(@heap.TopK::smallest(k, values=batch))
      } else if op == 15 {
        let batch : Array[Int32] = []
        let m = (next_rng() & 15) + 1
        for _ in 0..<m {
          let v = next_rng()
          batch.push(v)
          all_seen.push(v)
        }
        lg.offer_all(batch)
        sm.offer_all(batch)
      } else {
        let v = next_rng()
        all_seen.push(v)
        ignore(lg.offer(v))
        ignore(sm.offer(v))
      }
      if step % 300 == 299 {
        let sorted = all_seen.copy()
        sorted.sort()
        let n = sorted.length()
        let keep = if k < n { k } else { n }
        let exp_lg : Array[Int32] = []
        let exp_sm : Array[Int32] = []
        for i in 0..<keep {
          exp_lg.push(sorted[n - 1 - i])
          exp_sm.push(sorted[i])
        }
        assert_eq(lg.length(), keep)
        assert_eq(sm.length(), keep)
        assert_eq(lg.to_sorted_array(), exp_lg)
        assert_eq(sm.to_sorted_array(), exp_sm)
        if keep > 0 {
          assert_eq(lg.peek_threshold(), Some(exp_lg[keep - 1]))
          assert_eq(sm.peek_threshold(), Some(exp_sm[keep - 1]))
        } else {
          assert_eq(lg.peek_threshold(), None)
          assert_eq(sm.peek_threshold(), None)
        }
      }
    }
  }
}
