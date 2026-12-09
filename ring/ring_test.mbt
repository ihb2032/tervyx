///|
test "ring_buf zero and negative capacity" {
  let a : @ring.RingBuf[Int32] = RingBuf(0)
  let b : @ring.RingBuf[Int32] = RingBuf(-10)
  assert_eq(a.capacity(), 0)
  assert_eq(b.capacity(), 0)
  assert_eq(a.length(), 0)
  assert_eq(a.remaining_capacity(), 0)
  assert_true(a.is_empty())
  assert_true(a.is_full())
  assert_false(a.try_push_back(1))
  assert_false(a.try_push_front(1))
  assert_eq(a.push_overwrite(7), Some(7))
  assert_eq(a.push_overwrite_front(9), Some(9))
  assert_eq(a.front(), None)
  assert_eq(a.back(), None)
  assert_eq(a.pop_front(), None)
  assert_eq(a.pop_back(), None)
  assert_eq(a.get(0), None)
  assert_false(a.set(0, 1))
  let (v1, v2) = a.as_views()
  assert_true(v1.is_empty())
  assert_true(v2.is_empty())
  let dst : Array[Int32] = []
  a.append_to(dst)
  a.drain_into(dst)
  a.retain(fn(_) { true })
  a.extract_if(fn(_) { true }, dst)
  let mut visited = 0
  a.each(fn(_) { visited += 1 })
  assert_eq(visited, 0)
  assert_eq(dst, [])
  assert_eq(a.to_array(), [])
  assert_eq(a.iter().to_array(), [])
  assert_eq(a, b)
  debug_inspect(a, content="<RingBuf: []>")
}

///|
test "ring_buf constructors and ownership isolation" {
  let src = [10, 20, 30, 40, 50]
  let rb1 = @ring.RingBuf::from_array(src)
  src[0] = 999
  src.push(60)
  assert_eq(rb1.capacity(), 5)
  assert_eq(rb1.length(), 5)
  assert_eq(rb1.to_array(), [10, 20, 30, 40, 50])

  let rb2 = @ring.RingBuf::from_array([1, 2, 3, 4, 5], capacity=3)
  assert_eq(rb2.capacity(), 3)
  assert_eq(rb2.length(), 3)
  assert_eq(rb2.to_array(), [3, 4, 5])

  let rb3 = @ring.RingBuf::from_array([1, 2], capacity=5)
  assert_eq(rb3.capacity(), 5)
  assert_eq(rb3.length(), 2)
  assert_eq(rb3.remaining_capacity(), 3)
  assert_eq(rb3.to_array(), [1, 2])

  let rb4 = @ring.RingBuf::from_array([1, 2], capacity=0)
  assert_eq(rb4.capacity(), 0)
  assert_eq(rb4.to_array(), [])

  let rb5 = @ring.RingBuf::from_iter([1, 2, 3, 4, 5].iter(), 3)
  assert_eq(rb5.to_array(), [3, 4, 5])
  let rb6 = @ring.RingBuf::from_iter([1, 2, 3].iter(), 0)
  assert_eq(rb6.to_array(), [])
}

///|
test "ring_buf backpressure push pop front back get set" {
  let rb : @ring.RingBuf[Int32] = RingBuf(3)
  assert_true(rb.try_push_back(2))
  assert_true(rb.try_push_front(1))
  assert_true(rb.try_push_back(3))
  assert_true(rb.is_full())
  assert_false(rb.try_push_back(4))
  assert_false(rb.try_push_front(0))

  assert_eq(rb.front(), Some(1))
  assert_eq(rb.back(), Some(3))
  assert_eq(rb.get(-1), None)
  assert_eq(rb.get(0), Some(1))
  assert_eq(rb.get(1), Some(2))
  assert_eq(rb.get(2), Some(3))
  assert_eq(rb.get(3), None)

  assert_false(rb.set(-1, 99))
  assert_false(rb.set(3, 99))
  assert_true(rb.set(1, 20))
  assert_eq(rb.to_array(), [1, 20, 3])

  assert_eq(rb.pop_front(), Some(1))
  assert_eq(rb.pop_back(), Some(3))
  assert_eq(rb.pop_front(), Some(20))
  assert_eq(rb.pop_front(), None)
  assert_eq(rb.pop_back(), None)
  assert_true(rb.is_empty())
}

///|
test "ring_buf sliding window overwrite both ends and non-pow2 capacity" {
  let rb : @ring.RingBuf[Int32] = RingBuf(3)
  assert_eq(rb.push_overwrite(1), None)
  assert_eq(rb.push_overwrite(2), None)
  assert_eq(rb.push_overwrite(3), None)
  assert_eq(rb.push_overwrite(4), Some(1))
  assert_eq(rb.push_overwrite(5), Some(2))
  assert_eq(rb.push_overwrite(6), Some(3))
  assert_eq(rb.to_array(), [4, 5, 6])

  assert_eq(rb.push_overwrite_front(30), Some(6))
  assert_eq(rb.push_overwrite_front(20), Some(5))
  assert_eq(rb.to_array(), [20, 30, 4])

  rb.clear()
  assert_true(rb.is_empty())
  assert_eq(rb.push_overwrite_front(10), None)
  assert_eq(rb.push_overwrite_front(20), None)
  assert_eq(rb.to_array(), [20, 10])
}

///|
test "ring_buf as_views append_to drain_into each iter eq debug" {
  // Single contiguous segment (unwrapped)
  let rb = @ring.RingBuf::from_array([10, 20, 30], capacity=4)
  let (s1, s2) = rb.as_views()
  assert_eq(s1.to_owned(), [10, 20, 30])
  assert_eq(s2.to_owned(), [])

  let dst : Array[Int32] = [1]
  rb.append_to(dst)
  assert_eq(dst, [1, 10, 20, 30])
  let drained : Array[Int32] = [9]
  rb.drain_into(drained)
  assert_eq(drained, [9, 10, 20, 30])
  assert_true(rb.is_empty())

  // Wrapped two-segment layout
  let wrapped : @ring.RingBuf[Int32] = RingBuf(4)
  for i in 1..<=6 {
    ignore(wrapped.push_overwrite(i))
  }
  let (w1, w2) = wrapped.as_views()
  assert_eq(w1.to_owned(), [3, 4])
  assert_eq(w2.to_owned(), [5, 6])

  let acc : Array[Int32] = []
  wrapped.each(fn(v) { acc.push(v) })
  assert_eq(acc, [3, 4, 5, 6])
  assert_eq(wrapped.iter().to_array(), [3, 4, 5, 6])

  let dst2 : Array[Int32] = []
  wrapped.append_to(dst2)
  assert_eq(dst2, [3, 4, 5, 6])

  // Equality across different head offsets and capacities
  let same_vals = @ring.RingBuf::from_array([3, 4, 5, 6], capacity=8)
  let diff_val = @ring.RingBuf::from_array([3, 4, 99, 6])
  let diff_len = @ring.RingBuf::from_array([3, 4, 5])
  assert_eq(wrapped, same_vals)
  assert_not_eq(wrapped, diff_val)
  assert_not_eq(wrapped, diff_len)

  debug_inspect(wrapped, content="<RingBuf: [3, 4, 5, 6]>")

  let dst3 : Array[Int32] = []
  wrapped.drain_into(dst3)
  assert_eq(dst3, [3, 4, 5, 6])
  assert_true(wrapped.is_empty())
}

///|
test "ring_buf retain and extract_if across wrap boundaries" {
  // Partial retain on wrapped buffer
  let rb : @ring.RingBuf[Int32] = RingBuf(5)
  for i in 1..<=8 {
    ignore(rb.push_overwrite(i))
  }
  // Contains [4, 5, 6, 7, 8] wrapped across phys_cap = 8
  rb.retain(fn(x) { x % 2 == 0 })
  assert_eq(rb.to_array(), [4, 6, 8])
  // Retain all (write == read_logical on every slot)
  rb.retain(fn(_) { true })
  assert_eq(rb.to_array(), [4, 6, 8])
  // Retain none -> resets head/tail to 0
  rb.retain(fn(_) { false })
  assert_true(rb.is_empty())

  // extract_if on wrapped buffer
  let rb2 : @ring.RingBuf[Int32] = RingBuf(5)
  for i in 1..<=9 {
    ignore(rb2.push_overwrite(i))
  }
  // Contains [5, 6, 7, 8, 9]
  let extracted : Array[Int32] = []
  rb2.extract_if(fn(x) { x % 2 == 1 }, extracted)
  assert_eq(extracted, [5, 7, 9])
  assert_eq(rb2.to_array(), [6, 8])
  // extract_if matching nothing (write == read_logical path)
  let none_out : Array[Int32] = []
  rb2.extract_if(fn(_) { false }, none_out)
  assert_eq(none_out, [])
  assert_eq(rb2.to_array(), [6, 8])
  // extract_if matching everything -> empties buffer
  let all_out : Array[Int32] = []
  rb2.extract_if(fn(_) { true }, all_out)
  assert_eq(all_out, [6, 8])
  assert_true(rb2.is_empty())
}

///|
test "ring_buf differential fuzz across pow2 and non-pow2 capacities" {
  let caps : Array[Int32] = [1, 2, 3, 4, 5, 7, 8]
  let mut state : UInt32 = 0x1234_5678U
  for cap in caps {
    let rb : @ring.RingBuf[Int32] = RingBuf(cap)
    let model : Array[Int32] = []
    for step in 0..<1500 {
      state = state * 1664525U + 1013904223U
      let op = (state >> 24).reinterpret_as_int() % 11
      let val = step
      match op {
        0 | 1 => {
          let ok = rb.try_push_back(val)
          if model.length() < cap {
            assert_true(ok)
            model.push(val)
          } else {
            assert_false(ok)
          }
        }
        2 => {
          let ok = rb.try_push_front(val)
          if model.length() < cap {
            assert_true(ok)
            model.insert(0, val)
          } else {
            assert_false(ok)
          }
        }
        3 | 4 => {
          let ev = rb.push_overwrite(val)
          if model.length() == cap {
            let expected = model.remove(0)
            assert_eq(ev, Some(expected))
          } else {
            assert_eq(ev, None)
          }
          model.push(val)
        }
        5 => {
          let ev = rb.push_overwrite_front(val)
          if model.length() == cap {
            let expected = model.pop()
            assert_eq(ev, expected)
          } else {
            assert_eq(ev, None)
          }
          model.insert(0, val)
        }
        6 => {
          let popped = rb.pop_front()
          let expected : Int32? = if model.is_empty() {
            None
          } else {
            Some(model.remove(0))
          }
          assert_eq(popped, expected)
        }
        7 => {
          let popped = rb.pop_back()
          assert_eq(popped, model.pop())
        }
        8 => {
          let idx = (state & 15U).reinterpret_as_int()
          let got = rb.get(idx)
          let expected : Int32? = if idx < model.length() {
            Some(model[idx])
          } else {
            None
          }
          assert_eq(got, expected)
          let set_ok = rb.set(idx, val)
          if idx < model.length() {
            assert_true(set_ok)
            model[idx] = val
          } else {
            assert_false(set_ok)
          }
        }
        9 => {
          rb.retain(fn(x) { x % 3 != 0 })
          model.retain(fn(x) { x % 3 != 0 })
        }
        _ => {
          let got_ext : Array[Int32] = []
          let exp_ext : Array[Int32] = []
          rb.extract_if(fn(x) { x % 4 == 0 }, got_ext)
          let kept : Array[Int32] = []
          for x in model {
            if x % 4 == 0 {
              exp_ext.push(x)
            } else {
              kept.push(x)
            }
          }
          model.clear()
          for x in kept {
            model.push(x)
          }
          assert_eq(got_ext, exp_ext)
        }
      }
      assert_eq(rb.length(), model.length())
      assert_eq(rb.is_empty(), model.is_empty())
      assert_eq(rb.is_full(), model.length() == cap)
      assert_eq(rb.front(), model.get(0))
      assert_eq(rb.back(), model.last())
      if step % 25 == 0 {
        assert_eq(rb.to_array(), model)
      }
    }
    assert_eq(rb.to_array(), model)
  }
}

///|
suberror RingTestBoom {
  Boom
}

///|
test "RingBuf retain and extract_if exception safety across wrap boundary" {
  // Build wrapped RingBuf: cap=6 (phys=8), push 1..6, pop 2, push 7..8 -> wraps across physical end!
  let rb1 : @ring.RingBuf[Int32] = RingBuf(6)
  for x in [1, 2, 3, 4, 5, 6] {
    assert_true(rb1.try_push_back(x))
  }
  assert_eq(rb1.pop_front(), Some(1))
  assert_eq(rb1.pop_front(), Some(2))
  assert_true(rb1.try_push_back(7))
  assert_true(rb1.try_push_back(8))
  // Logical contents: [3, 4, 5, 6, 7, 8]
  let mut caught1 = false
  rb1.retain(x => {
    if x == 6 {
      raise RingTestBoom::Boom
    }
    x % 2 == 1
  }) catch {
    Boom => caught1 = true
  }
  assert_true(caught1)
  // 3 kept, 4 dropped, 5 kept, 6 raised -> [6, 7, 8] backshifted cleanly.
  assert_eq(rb1.to_array(), [3, 5, 6, 7, 8])

  let rb2 : @ring.RingBuf[Int32] = RingBuf(6)
  for x in [1, 2, 3, 4, 5, 6] {
    assert_true(rb2.try_push_back(x))
  }
  ignore(rb2.pop_front())
  ignore(rb2.pop_front())
  ignore(rb2.try_push_back(7))
  ignore(rb2.try_push_back(8))
  let ext2 : Array[Int32] = []
  let mut caught2 = false
  rb2.extract_if(
    x => {
      if x == 6 {
        raise RingTestBoom::Boom
      }
      x % 2 == 0
    },
    ext2,
  ) catch {
    Boom => caught2 = true
  }
  assert_true(caught2)
  assert_eq(ext2, [4])
  assert_eq(rb2.to_array(), [3, 5, 6, 7, 8])
}
