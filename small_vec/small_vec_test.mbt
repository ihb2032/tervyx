///|
fn next_rng(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
test "SmallVec4 ownership boundary, inline/spill transitions, traits, and iterators" {
  let def : @small_vec.SmallVec4[Int32] = Default::default()
  assert_true(def.is_empty())
  debug_inspect(def, content="<SmallVec4: []>")

  let src : FixedArray[Int32] = [1, 2, 3]
  let sv_inline = @small_vec.SmallVec4(src)
  src[0] = 999
  assert_true(sv_inline.is_inline())
  assert_eq(sv_inline.to_array(), [1, 2, 3])
  debug_inspect(sv_inline, content="<SmallVec4: [1, 2, 3]>")

  let src_big : FixedArray[Int32] = [10, 20, 30, 40, 50]
  let sv_big = @small_vec.SmallVec4::from_array(src_big)
  src_big[0] = -1
  assert_false(sv_big.is_inline())
  assert_eq(sv_big.get(2), Some(30))
  assert_eq(sv_big.to_array(), [10, 20, 30, 40, 50])

  let from_it = @small_vec.SmallVec4::from_iter([7, 8, 9].iter())
  assert_eq(from_it.iter().collect(), [7, 8, 9])

  // Exercise each() in both inline and spilled states + Eq mismatch paths.
  let mut sum = 0
  sv_inline.each(x => sum += x)
  assert_eq(sum, 6)
  sv_big.each(x => sum += x)
  assert_eq(sum, 156)
  assert_false(sv_inline == sv_big)
  assert_false(sv_inline == SmallVec4([1, 2, 4]))
  assert_true(sv_inline == SmallVec4([1, 2, 3]))

  // Negative / oversized truncate and out-of-bounds guards.
  assert_eq(sv_inline.get(-1), None)
  assert_eq(sv_inline.get(3), None)
  assert_false(sv_inline.set(-1, 0))
  assert_false(sv_inline.set(3, 0))
  assert_false(sv_inline.insert(-1, 0))
  assert_false(sv_inline.insert(4, 0))
  assert_eq(sv_inline.remove(-1), None)
  assert_eq(sv_inline.remove(3), None)
  assert_eq(sv_inline.swap_remove(-1), None)
  assert_eq(sv_inline.swap_remove(3), None)
  sv_inline.truncate(10)
  assert_eq(sv_inline.length(), 3)
  sv_inline.truncate(-5)
  assert_true(sv_inline.is_empty())
  assert_eq(sv_inline.pop(), None)

  // Insert causing inline -> heap spill at len == 4.
  let sv4 = @small_vec.SmallVec4([1, 2, 3, 4])
  for i in 0..<4 {
    assert_eq(sv4.get(i), Some(i + 1))
  }
  assert_true(sv4.insert(2, 99))
  assert_false(sv4.is_inline())
  assert_eq(sv4.to_array(), [1, 2, 99, 3, 4])
  // Go append_to, retain (heap & inline), and drain_into (heap & inline).
  let dst4 : Array[Int32] = []
  sv4.append_to(dst4)
  assert_eq(dst4, [1, 2, 99, 3, 4])
  sv4.retain(x => x != 2)
  assert_eq(sv4.to_array(), [1, 99, 3, 4])
  // Shrink back to inline once len <= 4.
  sv4.shrink_to_inline()
  assert_true(sv4.is_inline())
  sv4.retain(x => x != 99)
  assert_eq(sv4.to_array(), [1, 3, 4])
  let dst4_in : Array[Int32] = []
  sv4.append_to(dst4_in)
  assert_eq(dst4_in, [1, 3, 4])
  sv4.drain_into(dst4_in)
  assert_true(sv4.is_empty())
  assert_eq(dst4_in, [1, 3, 4, 1, 3, 4])
  let sv4_heap = @small_vec.SmallVec4([1, 2, 3, 4, 5])
  let dst4_heap : Array[Int32] = []
  sv4_heap.drain_into(dst4_heap)
  assert_true(sv4_heap.is_empty())
  assert_true(sv4_heap.is_inline())
  assert_eq(dst4_heap, [1, 2, 3, 4, 5])
}

///|
test "SmallVec4 differential test against Array (4000 steps)" {
  let rng = Ref(0x1020304050607080UL)
  let sv : @small_vec.SmallVec4[Int32] = SmallVec4([])
  let ref_arr : Array[Int32] = []
  for step in 0..<4000 {
    let op = (next_rng(rng) % 10UL).to_int()
    match op {
      0 | 1 | 2 => {
        let val = step
        sv.push(val)
        ref_arr.push(val)
      }
      3 => assert_eq(sv.pop(), ref_arr.pop())
      4 =>
        if ref_arr.length() > 0 {
          let idx = (next_rng(rng) % ref_arr.length().to_uint64()).to_int()
          let val = step * 3
          assert_true(sv.set(idx, val))
          ref_arr[idx] = val
        }
      5 => {
        let idx = (next_rng(rng) % (ref_arr.length() + 1).to_uint64()).to_int()
        assert_true(sv.insert(idx, step))
        ref_arr.insert(idx, step)
      }
      6 =>
        if ref_arr.length() > 0 {
          let idx = (next_rng(rng) % ref_arr.length().to_uint64()).to_int()
          assert_eq(sv.remove(idx), Some(ref_arr.remove(idx)))
        }
      7 =>
        if ref_arr.length() > 0 {
          let idx = (next_rng(rng) % ref_arr.length().to_uint64()).to_int()
          let exp = ref_arr[idx]
          let last = ref_arr.length() - 1
          if idx != last {
            ref_arr[idx] = ref_arr[last]
          }
          ignore(ref_arr.pop())
          assert_eq(sv.swap_remove(idx), Some(exp))
        }
      8 => {
        let target = (next_rng(rng) % 7UL).to_int()
        sv.truncate(target)
        if target < ref_arr.length() {
          ref_arr.truncate(target)
        }
        sv.shrink_to_inline()
      }
      _ =>
        if ref_arr.length() > 10 {
          sv.clear()
          ref_arr.clear()
        }
    }
    assert_eq(sv.length(), ref_arr.length())
    assert_eq(sv.is_empty(), ref_arr.is_empty())
    assert_eq(sv.to_array(), ref_arr)
  }
}

///|
test "SmallVec8 ownership boundary and differential test (4000 steps)" {
  let def : @small_vec.SmallVec8[Int32] = Default::default()
  assert_true(def.is_empty())
  debug_inspect(def, content="<SmallVec8: []>")

  let src : FixedArray[Int32] = [1, 2, 3, 4, 5, 6, 7, 8]
  let sv8 = @small_vec.SmallVec8(src)
  src[0] = -1
  assert_true(sv8.is_inline())
  for i in 0..<8 {
    assert_eq(sv8.get(i), Some(i + 1))
  }
  assert_eq(sv8.to_array(), [1, 2, 3, 4, 5, 6, 7, 8])
  assert_true(sv8.insert(3, 99))
  assert_false(sv8.is_inline())
  assert_eq(sv8.to_array(), [1, 2, 3, 99, 4, 5, 6, 7, 8])
  let big = @small_vec.SmallVec8([0, 1, 2, 3, 4, 5, 6, 7, 8, 9])
  assert_false(big.is_inline())
  assert_eq(big.get(9), Some(9))
  let dst8 : Array[Int32] = []
  big.append_to(dst8)
  assert_eq(dst8.length(), 10)
  big.retain(x => x % 2 == 0)
  assert_eq(big.to_array(), [0, 2, 4, 6, 8])
  let dst8_drain : Array[Int32] = []
  big.drain_into(dst8_drain)
  assert_eq(dst8_drain, [0, 2, 4, 6, 8])
  assert_true(big.is_inline())
  let sv8_in = @small_vec.SmallVec8([10, 20, 30])
  sv8_in.retain(x => x != 20)
  let dst8_in : Array[Int32] = []
  sv8_in.append_to(dst8_in)
  sv8_in.drain_into(dst8_in)
  assert_eq(dst8_in, [10, 30, 10, 30])
  let mut total = 0
  sv8.each(x => total += x)
  assert_eq(total, 135)
  let inline_sv = @small_vec.SmallVec8::from_iter([1, 2, 3].iter())
  inline_sv.each(x => total += x)
  assert_eq(total, 141)
  assert_eq(inline_sv.iter().collect(), [1, 2, 3])
  assert_false(inline_sv == sv8)
  assert_false(inline_sv == SmallVec8([1, 2, 9]))
  assert_true(inline_sv == SmallVec8([1, 2, 3]))
  assert_eq(inline_sv.get(-1), None)
  assert_false(inline_sv.set(5, 0))
  assert_false(inline_sv.insert(-1, 0))
  assert_eq(inline_sv.remove(5), None)
  assert_eq(inline_sv.swap_remove(5), None)
  inline_sv.truncate(-2)
  assert_eq(inline_sv.pop(), None)

  let rng = Ref(0xA1B2C3D4E5F60718UL)
  let sv : @small_vec.SmallVec8[Int32] = SmallVec8([])
  let ref_arr : Array[Int32] = []
  for step in 0..<4000 {
    let op = (next_rng(rng) % 10UL).to_int()
    match op {
      0 | 1 | 2 => {
        sv.push(step)
        ref_arr.push(step)
      }
      3 => assert_eq(sv.pop(), ref_arr.pop())
      4 =>
        if ref_arr.length() > 0 {
          let idx = (next_rng(rng) % ref_arr.length().to_uint64()).to_int()
          assert_true(sv.set(idx, step))
          ref_arr[idx] = step
        }
      5 => {
        let idx = (next_rng(rng) % (ref_arr.length() + 1).to_uint64()).to_int()
        assert_true(sv.insert(idx, step))
        ref_arr.insert(idx, step)
      }
      6 =>
        if ref_arr.length() > 0 {
          let idx = (next_rng(rng) % ref_arr.length().to_uint64()).to_int()
          assert_eq(sv.remove(idx), Some(ref_arr.remove(idx)))
        }
      7 =>
        if ref_arr.length() > 0 {
          let idx = (next_rng(rng) % ref_arr.length().to_uint64()).to_int()
          let exp = ref_arr[idx]
          let last = ref_arr.length() - 1
          if idx != last {
            ref_arr[idx] = ref_arr[last]
          }
          ignore(ref_arr.pop())
          assert_eq(sv.swap_remove(idx), Some(exp))
        }
      8 => {
        let target = (next_rng(rng) % 11UL).to_int()
        sv.truncate(target)
        if target < ref_arr.length() {
          ref_arr.truncate(target)
        }
        sv.shrink_to_inline()
      }
      _ =>
        if ref_arr.length() > 14 {
          sv.clear()
          ref_arr.clear()
        }
    }
    assert_eq(sv.length(), ref_arr.length())
    assert_eq(sv.is_empty(), ref_arr.is_empty())
    assert_eq(sv.to_array(), ref_arr)
  }
}

///|
test "StaticVec differential test, bounds, and traits" {
  let empty = @small_vec.StaticVec(-3)
  assert_eq(empty.capacity(), 0)
  assert_true(empty.is_full())
  assert_false(empty.try_push(1))

  let v : @small_vec.StaticVec[Int32] = StaticVec(4)
  let other : @small_vec.StaticVec[Int32] = StaticVec(4)
  assert_true(v == other)
  assert_true(v.is_empty())
  assert_eq(v.remaining_capacity(), 4)
  assert_eq(v.pop(), None)
  assert_eq(v.get(0), None)
  assert_false(v.set(0, 1))
  assert_eq(v.swap_remove(0), None)
  assert_true(v.try_push(10))
  assert_false(v == other)
  assert_true(other.try_push(99))
  assert_false(v == other)
  assert_true(v.try_push(20))
  assert_true(v.try_push(30))
  assert_true(v.try_push(40))
  assert_false(v.try_push(50))
  assert_true(v.is_full())
  assert_eq(v.remaining_capacity(), 0)
  assert_eq(v.get(2), Some(30))
  assert_true(v.set(1, 25))
  debug_inspect(v, content="<StaticVec: [10, 25, 30, 40]>")
  let mut sv_sum = 0
  v.each(x => sv_sum += x)
  assert_eq(sv_sum, 105)
  let sv_buf : Array[Int32] = []
  v.append_to(sv_buf)
  assert_eq(sv_buf, [10, 25, 30, 40])
  assert_eq(v.iter().collect(), [10, 25, 30, 40])
  v.retain(x => x != 25)
  assert_eq(v.to_array(), [10, 30, 40])
  assert_eq(v.swap_remove(0), Some(10))
  assert_eq(v.to_array(), [40, 30])
  assert_eq(v.pop(), Some(30))
  let drained_sv : Array[Int32] = []
  v.drain_into(drained_sv)
  assert_eq(drained_sv, [40])
  assert_eq(v.length(), 0)
  ignore(v.try_push(7))
  v.clear()
  assert_eq(v.length(), 0)
  assert_eq(v.to_array(), [])
}

///|
test "SmallBitSet edge cases, traits, and 4000-step differential test against Map" {
  let def : @small_vec.SmallBitSet = Default::default()
  assert_true(def.is_empty())
  debug_inspect(def, content="<SmallBitSet: []>")

  let bs = @small_vec.SmallBitSet(capacity=32)
  assert_true(bs.is_inline())
  assert_true(bs.is_empty())
  assert_eq(bs.min(), None)
  assert_eq(bs.next_one(100), None)
  assert_false(bs.insert(-1))
  assert_false(bs.remove(-1))
  assert_false(bs.remove(100))
  assert_false(bs.contains(-1))
  assert_false(bs.toggle(-1))

  let big = @small_vec.SmallBitSet(capacity=200)
  assert_false(big.is_inline())
  assert_true(big.is_empty())
  assert_eq(big.next_one(500), None)
  assert_false(big.remove(500))
  assert_true(big.insert(150))
  assert_eq(big.next_one(-5), Some(150))
  assert_eq(big.next_one(151), None)

  // Ensure word growth doubling loop when jumping far ahead.
  let jump = @small_vec.SmallBitSet()
  assert_true(jump.insert(5))
  assert_true(jump.insert(300))
  assert_true(jump.insert(2000))
  assert_eq(jump.to_array(), [5, 300, 2000])
  let jump_buf : Array[Int32] = []
  jump.append_to(jump_buf)
  assert_eq(jump_buf, [5, 300, 2000])
  let jump_each : Array[Int32] = []
  jump.each(b => jump_each.push(b))
  assert_eq(jump_each, [5, 300, 2000])
  let jump_drain : Array[Int32] = []
  jump.drain_into(jump_drain)
  assert_eq(jump_drain, [5, 300, 2000])
  assert_true(jump.is_empty())
  assert_true(jump.is_inline())
  assert_true(jump.insert(5))
  assert_true(jump.insert(300))
  assert_true(jump.insert(2000))
  assert_false(jump == bs)

  // Union / intersect / difference across inline & heap combinations.
  let u_in = @small_vec.SmallBitSet()
  ignore(u_in.insert(2))
  let u_heap_empty = @small_vec.SmallBitSet(capacity=128)
  u_in.union_with(u_heap_empty)
  assert_true(u_in.is_inline())
  assert_eq(u_in.to_array(), [2])
  let u_heap_low = @small_vec.SmallBitSet(capacity=128)
  ignore(u_heap_low.insert(7))
  ignore(u_heap_low.insert(31))
  ignore(u_heap_low.insert(32))
  ignore(u_heap_low.insert(63))
  u_in.union_with(u_heap_low)
  assert_true(u_in.is_inline())
  assert_eq(u_in.to_array(), [2, 7, 31, 32, 63])
  assert_eq(u_in.iter().collect(), [2, 7, 31, 32, 63])
  assert_eq(u_in.next_one(32), Some(32))
  assert_eq(u_in.next_one(33), Some(63))
  assert_eq(u_in.next_one(64), None)
  let in_buf : Array[Int32] = []
  u_in.append_to(in_buf)
  assert_eq(in_buf, [2, 7, 31, 32, 63])
  let in_each : Array[Int32] = []
  u_in.each(b => in_each.push(b))
  assert_eq(in_each, [2, 7, 31, 32, 63])
  u_heap_low.union_with(u_in)
  assert_eq(u_heap_low.to_array(), [2, 7, 31, 32, 63])
  assert_eq(u_heap_low.iter().collect(), [2, 7, 31, 32, 63])
  assert_true(u_in == u_heap_low)
  ignore(u_heap_low.insert(100))
  assert_false(u_in == u_heap_low)
  u_in.union_with(u_heap_low)
  assert_eq(u_in.to_array(), [2, 7, 31, 32, 63, 100])
  assert_eq(u_in.iter().collect(), [2, 7, 31, 32, 63, 100])
  let small_other = @small_vec.SmallBitSet()
  ignore(small_other.insert(7))
  u_in.intersect_with(small_other)
  assert_eq(u_in.to_array(), [7])
  u_in.difference_with(small_other)
  assert_true(u_in.is_empty())
  assert_eq(u_in.iter().collect(), [])

  // Randomized differential test across bits 0..220.
  let rng = Ref(0x5566778899AABBCCUL)
  let set_a = @small_vec.SmallBitSet()
  let ref_a : Map[Int32, Unit] = Map([])
  let set_b = @small_vec.SmallBitSet()
  let ref_b : Map[Int32, Unit] = Map([])
  for _ in 0..<4000 {
    let op = (next_rng(rng) % 9UL).to_int()
    let bit = (next_rng(rng) % 220UL).to_int()
    match op {
      0 | 1 => {
        let existed = ref_a.contains(bit)
        assert_eq(set_a.insert(bit), !existed)
        ref_a[bit] = ()
      }
      2 => {
        let existed = ref_a.contains(bit)
        assert_eq(set_a.remove(bit), existed)
        ref_a.remove(bit)
      }
      3 => {
        let existed = ref_a.contains(bit)
        assert_eq(set_a.toggle(bit), !existed)
        if existed {
          ref_a.remove(bit)
        } else {
          ref_a[bit] = ()
        }
      }
      4 => {
        assert_eq(set_a.contains(bit), ref_a.contains(bit))
        ignore(set_b.insert(bit))
        ref_b[bit] = ()
      }
      5 => {
        set_a.union_with(set_b)
        for k, _ in ref_b {
          ref_a[k] = ()
        }
      }
      6 => {
        set_a.intersect_with(set_b)
        let kept : Array[Int32] = []
        for k, _ in ref_a {
          if !ref_b.contains(k) {
            kept.push(k)
          }
        }
        for k in kept {
          ref_a.remove(k)
        }
      }
      7 => {
        set_a.difference_with(set_b)
        for k, _ in ref_b {
          ref_a.remove(k)
        }
      }
      _ => {
        set_a.clear()
        ref_a.clear()
        set_b.clear()
        ref_b.clear()
      }
    }
    assert_eq(set_a.length(), ref_a.length())
    assert_eq(set_a.is_empty(), ref_a.is_empty())
    let expected = ref_a.keys().collect()
    expected.sort()
    assert_eq(set_a.to_array(), expected)
    assert_eq(set_a.min(), expected.get(0))
  }
}

///|
suberror RetainBoom

///|
test "SmallVec4/SmallVec8/StaticVec retain preserves untested elements on error" {
  // SmallVec4 inline
  let sv4_in = @small_vec.SmallVec4([1, 2, 3, 4])
  try
    sv4_in.retain(x => {
      if x == 1 {
        false
      } else if x == 2 {
        true
      } else {
        raise RetainBoom
      }
    })
  catch {
    RetainBoom => ()
  } noraise {
    _ => fail("expected RetainBoom")
  }
  assert_eq(sv4_in.to_array(), [2, 3, 4])

  // SmallVec4 heap
  let sv4_heap = @small_vec.SmallVec4([1, 2, 3, 4, 5])
  try
    sv4_heap.retain(x => {
      if x == 1 {
        false
      } else if x == 2 {
        true
      } else {
        raise RetainBoom
      }
    })
  catch {
    RetainBoom => ()
  } noraise {
    _ => fail("expected RetainBoom")
  }
  assert_eq(sv4_heap.to_array(), [2, 3, 4, 5])

  // SmallVec8 inline
  let sv8_in = @small_vec.SmallVec8([10, 20, 30, 40])
  try
    sv8_in.retain(x => {
      if x == 10 {
        false
      } else if x == 20 {
        true
      } else {
        raise RetainBoom
      }
    })
  catch {
    RetainBoom => ()
  } noraise {
    _ => fail("expected RetainBoom")
  }
  assert_eq(sv8_in.to_array(), [20, 30, 40])

  // SmallVec8 heap
  let sv8_heap = @small_vec.SmallVec8([1, 2, 3, 4, 5, 6, 7, 8, 9])
  try
    sv8_heap.retain(x => {
      if x == 1 {
        false
      } else if x == 2 {
        true
      } else {
        raise RetainBoom
      }
    })
  catch {
    RetainBoom => ()
  } noraise {
    _ => fail("expected RetainBoom")
  }
  assert_eq(sv8_heap.to_array(), [2, 3, 4, 5, 6, 7, 8, 9])

  // StaticVec
  let st : @small_vec.StaticVec[Int32] = StaticVec(5)
  ignore(st.try_push(1))
  ignore(st.try_push(2))
  ignore(st.try_push(3))
  ignore(st.try_push(4))
  try
    st.retain(x => {
      if x == 1 {
        false
      } else if x == 2 {
        true
      } else {
        raise RetainBoom
      }
    })
  catch {
    RetainBoom => ()
  } noraise {
    _ => fail("expected RetainBoom")
  }
  assert_eq(st.to_array(), [2, 3, 4])
}

///|
test "SmallVec4/SmallVec8/StaticVec extract_if normal and exception safety" {
  // SmallVec4 inline & heap
  let sv4_in = @small_vec.SmallVec4([1, 2, 3, 4])
  let ext4_in : Array[Int32] = []
  sv4_in.extract_if(x => x % 2 == 0, ext4_in)
  assert_eq(ext4_in, [2, 4])
  assert_eq(sv4_in.to_array(), [1, 3])
  let sv4_in_err = @small_vec.SmallVec4([10, 20, 30, 40])
  let ext4_in_err : Array[Int32] = []
  try
    sv4_in_err.extract_if(
      x => {
        if x == 10 {
          true
        } else if x == 20 {
          false
        } else {
          raise RetainBoom
        }
      },
      ext4_in_err,
    )
  catch {
    RetainBoom => ()
  } noraise {
    _ => fail("expected RetainBoom")
  }
  assert_eq(ext4_in_err, [10])
  assert_eq(sv4_in_err.to_array(), [20, 30, 40])

  let sv4_h = @small_vec.SmallVec4([1, 2, 3, 4, 5, 6])
  let ext4_h : Array[Int32] = []
  sv4_h.extract_if(x => x % 2 == 1, ext4_h)
  assert_eq(ext4_h, [1, 3, 5])
  assert_eq(sv4_h.to_array(), [2, 4, 6])
  let sv4_h_err = @small_vec.SmallVec4([1, 2, 3, 4, 5])
  let ext4_h_err : Array[Int32] = []
  try
    sv4_h_err.extract_if(
      x => if x == 1 { true } else if x == 2 { false } else { raise RetainBoom },
      ext4_h_err,
    )
  catch {
    RetainBoom => ()
  } noraise {
    _ => fail("expected RetainBoom")
  }
  assert_eq(ext4_h_err, [1])
  assert_eq(sv4_h_err.to_array(), [2, 3, 4, 5])

  // SmallVec8 inline & heap
  let sv8_in = @small_vec.SmallVec8([1, 2, 3, 4, 5])
  let ext8_in : Array[Int32] = []
  sv8_in.extract_if(x => x % 2 == 0, ext8_in)
  assert_eq(ext8_in, [2, 4])
  assert_eq(sv8_in.to_array(), [1, 3, 5])
  let sv8_in_err = @small_vec.SmallVec8([10, 20, 30, 40])
  let ext8_in_err : Array[Int32] = []
  try
    sv8_in_err.extract_if(
      x => {
        if x == 10 {
          true
        } else if x == 20 {
          false
        } else {
          raise RetainBoom
        }
      },
      ext8_in_err,
    )
  catch {
    RetainBoom => ()
  } noraise {
    _ => fail("expected RetainBoom")
  }
  assert_eq(ext8_in_err, [10])
  assert_eq(sv8_in_err.to_array(), [20, 30, 40])

  let sv8_h = @small_vec.SmallVec8([1, 2, 3, 4, 5, 6, 7, 8, 9])
  let ext8_h : Array[Int32] = []
  sv8_h.extract_if(x => x % 2 == 1, ext8_h)
  assert_eq(ext8_h, [1, 3, 5, 7, 9])
  assert_eq(sv8_h.to_array(), [2, 4, 6, 8])
  let sv8_h_err = @small_vec.SmallVec8([1, 2, 3, 4, 5, 6, 7, 8, 9])
  let ext8_h_err : Array[Int32] = []
  try
    sv8_h_err.extract_if(
      x => if x == 1 { true } else if x == 2 { false } else { raise RetainBoom },
      ext8_h_err,
    )
  catch {
    RetainBoom => ()
  } noraise {
    _ => fail("expected RetainBoom")
  }
  assert_eq(ext8_h_err, [1])
  assert_eq(sv8_h_err.to_array(), [2, 3, 4, 5, 6, 7, 8, 9])

  // StaticVec normal & error safety
  let st : @small_vec.StaticVec[Int32] = StaticVec(6)
  for x in [1, 2, 3, 4, 5] {
    ignore(st.try_push(x))
  }
  let ext_st : Array[Int32] = []
  st.extract_if(x => x % 2 == 0, ext_st)
  assert_eq(ext_st, [2, 4])
  assert_eq(st.to_array(), [1, 3, 5])
  let ext_st_err : Array[Int32] = []
  try
    st.extract_if(
      x => if x == 1 { true } else if x == 3 { false } else { raise RetainBoom },
      ext_st_err,
    )
  catch {
    RetainBoom => ()
  } noraise {
    _ => fail("expected RetainBoom")
  }
  assert_eq(ext_st_err, [1])
  assert_eq(st.to_array(), [3, 5])
}
