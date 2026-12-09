///|
test "dary_heap_empty_default_and_constructors" {
  let empty : @heap.DaryHeap[Int32] = Default::default()
  assert_eq(empty.length(), 0)
  assert_true(empty.is_empty())
  assert_eq(empty.capacity(), 0)
  assert_eq(empty.peek(), None)
  assert_eq(empty.pop(), None)
  assert_eq(empty.push_pop(42), 42)
  assert_eq(empty.replace_top(42), None)
  assert_true(empty.is_empty())
  empty.clear()
  empty.reserve(0)
  empty.reserve(-5)
  empty.shrink_to_fit()
  empty.retain(_ => true)
  let out : Array[Int32] = []
  empty.extract_if(_ => true, out)
  empty.append_to(out)
  empty.drain_into(out)
  empty.drain_sorted_into(out)
  assert_eq(out, [])
  assert_eq(empty.to_array(), [])
  assert_eq(empty.to_sorted_array(), [])
  assert_eq(empty.iter().collect(), [])
  let mut visited = 0
  empty.each(_ => visited += 1)
  assert_eq(visited, 0)
  debug_inspect(empty, content="<DaryHeap: []>")

  // Negative capacity & from_array alias & from_iter & layout-independent Eq
  let h1 : @heap.DaryHeap[Int32] = @heap.DaryHeap::from_array(
    [5, 2, 9, 1, 7, 3],
    capacity=-10,
  )
  assert_eq(h1.length(), 6)
  assert_eq(h1.peek(), Some(1))
  let h2 = @heap.DaryHeap::from_iter([3, 7, 1, 9, 2, 5].iter())
  assert_eq(h1, h2)
  assert_eq(h1.to_sorted_array(), [1, 2, 3, 5, 7, 9])
  // to_sorted_array must not mutate h1
  assert_eq(h1.length(), 6)
  h2.push(100)
  assert_true(h1 != h2)
  let h3 = @heap.DaryHeap([1, 2, 3, 5, 7, 8])
  assert_true(h1 != h3)

  // Constructor with larger explicit capacity than input
  let h4 = @heap.DaryHeap([4, 2], capacity=32)
  assert_eq(h4.capacity(), 32)
  assert_eq(h4.peek(), Some(2))
}

///|
test "dary_heap_all_4way_tournament_lanes_and_partial_quads" {
  // Exercise sift_down when each of the 4 sibling lanes (v0, v1, v2, v3) wins
  // and when partial leaf quads have 1, 2, or 3 children.
  let h0 = @heap.DaryHeap([10, 1, 5, 6, 7]) // lane 0 wins
  assert_eq(h0.pop(), Some(1))
  let h1 = @heap.DaryHeap([10, 5, 1, 6, 7]) // lane 1 wins
  assert_eq(h1.pop(), Some(1))
  let h2 = @heap.DaryHeap([10, 5, 6, 1, 7]) // lane 2 wins
  assert_eq(h2.pop(), Some(1))
  let h3 = @heap.DaryHeap([10, 5, 6, 7, 1]) // lane 3 wins
  assert_eq(h3.pop(), Some(1))

  // Partial quads (sizes 2, 3, 4 -> 1, 2, 3 children under root)
  for n in 2..<=4 {
    let vals : Array[Int32] = Array::makei(n, i => n - i)
    let h = @heap.DaryHeap(vals)
    let drained : Array[Int32] = []
    h.drain_sorted_into(drained)
    let expected : Array[Int32] = Array::makei(n, i => i + 1)
    assert_eq(drained, expected)
  }

  // Exercise deep multi-level 4-ary heap (> 21 elements -> 3 levels)
  let deep : @heap.DaryHeap[Int32] = DaryHeap([])
  for i in 0..<30 {
    deep.push((i * 19 + 7) % 30)
  }
  assert_eq(deep.push_pop(-1), -1)
  assert_eq(deep.push_pop(5), 0)
  assert_eq(deep.replace_top(25), Some(1))
  let sorted : Array[Int32] = []
  deep.drain_sorted_into(sorted)
  assert_eq(sorted.length(), 30)
  for i in 1..<sorted.length() {
    assert_true(sorted[i - 1] <= sorted[i])
  }
}

///|
test "dary_heap_retain_extract_reserve_shrink_iter_export" {
  let h = @heap.DaryHeap([8, 3, 6, 1, 9, 2, 7, 4, 5])
  // retain keep-all (no heapify) then filter evens
  h.retain(_ => true)
  h.retain(x => x % 2 == 0)
  assert_eq(h.to_sorted_array(), [2, 4, 6, 8])

  // extract_if match-none then extract values <= 4
  let ext : Array[Int32] = []
  h.extract_if(_ => false, ext)
  assert_eq(ext, [])
  h.extract_if(x => x <= 4, ext)
  ext.sort()
  assert_eq(ext, [2, 4])
  assert_eq(h.to_sorted_array(), [6, 8])

  // each, iter, append_to, reserve, shrink_to_fit, drain_into
  let mut each_sum = 0
  h.each(x => each_sum += x)
  assert_eq(each_sum, 14)
  assert_eq(h.iter().collect().length(), 2)
  let buf : Array[Int32] = [0]
  h.append_to(buf)
  assert_eq(buf.length(), 3)

  h.reserve(4)
  h.reserve(64)
  assert_true(h.capacity() >= 66)
  h.shrink_to_fit()
  assert_eq(h.capacity(), 2)
  // Already tight -> no-op
  h.shrink_to_fit()
  assert_eq(h.capacity(), 2)

  let drained : Array[Int32] = []
  h.drain_into(drained)
  drained.sort()
  assert_eq(drained, [6, 8])
  assert_true(h.is_empty())
  h.shrink_to_fit()
  assert_eq(h.capacity(), 0)
}

///|
test "dary_heap_differential_fuzz_10000_steps" {
  let h : @heap.DaryHeap[Int32] = DaryHeap([])
  let model : Array[Int32] = []
  let mut rng : UInt32 = 0xCAFE_BABEU
  for step in 0..<10000 {
    rng = rng * 1664525U + 1013904223U
    let op = (rng >> 24).reinterpret_as_int() % 10
    let v = ((rng >> 8).reinterpret_as_int() & 0x3FF) - 200
    if op < 4 {
      // push
      h.push(v)
      model.push(v)
      model.sort()
    } else if op < 6 {
      // pop
      let got = h.pop()
      let exp = if model.length() > 0 { Some(model.remove(0)) } else { None }
      assert_eq(got, exp)
    } else if op == 6 {
      // peek
      let exp = if model.length() > 0 { Some(model[0]) } else { None }
      assert_eq(h.peek(), exp)
    } else if op == 7 {
      // push_pop
      let got = h.push_pop(v)
      model.push(v)
      model.sort()
      let exp = model.remove(0)
      assert_eq(got, exp)
    } else if op == 8 {
      // replace_top
      let got = h.replace_top(v)
      let exp = if model.length() > 0 {
        let old = model.remove(0)
        model.push(v)
        model.sort()
        Some(old)
      } else {
        None
      }
      assert_eq(got, exp)
    } else if step % 150 == 0 {
      // retain
      h.retain(x => x >= 0)
      let mut w = 0
      for r in 0..<model.length() {
        if model[r] >= 0 {
          model[w] = model[r]
          w += 1
        }
      }
      while model.length() > w {
        ignore(model.pop())
      }
    } else if step % 300 == 0 {
      h.clear()
      model.clear()
    }
    assert_eq(h.length(), model.length())
    if step % 50 == 0 {
      assert_eq(h.to_sorted_array(), model)
    }
  }
  let final_sorted : Array[Int32] = []
  h.drain_sorted_into(final_sorted)
  assert_eq(final_sorted, model)
  assert_true(h.is_empty())
}

///|
suberror HeapTestBoom {
  Boom
}

///|
test "DaryHeap retain and extract_if exception safety backshift and heapify" {
  // DaryHeap::retain raising mid-way must backshift untested elements and restore heap order.
  let h1 = @heap.DaryHeap([1, 2, 3, 4, 5, 6, 7, 8])
  let mut caught1 = false
  let mut seen1 = 0
  h1.retain(x => {
    seen1 += 1
    if seen1 == 4 {
      raise HeapTestBoom::Boom
    }
    x % 2 == 1
  }) catch {
    Boom => caught1 = true
  }
  assert_true(caught1)
  let out1 : Array[Int32] = []
  h1.drain_sorted_into(out1)
  assert_true(out1.length() >= 5)
  for i in 1..<out1.length() {
    assert_true(out1[i - 1] <= out1[i])
  }

  // DaryHeap::extract_if raising mid-way must backshift untested elements and restore heap order.
  let h2 = @heap.DaryHeap([1, 2, 3, 4, 5, 6, 7, 8])
  let ext2 : Array[Int32] = []
  let mut caught2 = false
  let mut seen2 = 0
  h2.extract_if(
    x => {
      seen2 += 1
      if seen2 == 4 {
        raise HeapTestBoom::Boom
      }
      x % 2 == 0
    },
    ext2,
  ) catch {
    Boom => caught2 = true
  }
  assert_true(caught2)
  let out2 : Array[Int32] = []
  h2.drain_sorted_into(out2)
  assert_eq(ext2.length() + out2.length(), 8)
  for i in 1..<out2.length() {
    assert_true(out2[i - 1] <= out2[i])
  }
}
