///|
test "IntSet constructors, default, empty behavior, and sentinel integers" {
  let empty : @flat_map.IntSet = Default::default()
  assert_eq(empty.length(), 0)
  assert_true(empty.is_empty())
  assert_eq(empty.capacity(), 0)
  assert_false(empty.contains(0))
  assert_false(empty.remove(0))
  empty.clear()
  empty.shrink_to_fit()
  empty.reserve(0)
  empty.reserve(-5)
  assert_eq(empty.capacity(), 0)
  assert_eq(empty.to_array(), [])
  let drained : Array[Int32] = [99]
  empty.drain_into(drained)
  assert_eq(drained, [99])
  let appended : Array[Int32] = [7]
  empty.append_to(appended)
  assert_eq(appended, [7])

  let min_i32 = -2147483648
  let max_i32 = 2147483647
  let s = @flat_map.IntSet([0, min_i32, max_i32, -1, 42, 0, -1])
  assert_eq(s.length(), 5)
  assert_false(s.is_empty())
  assert_true(s.contains(0))
  assert_true(s.contains(min_i32))
  assert_true(s.contains(max_i32))
  assert_true(s.contains(-1))
  assert_true(s.contains(42))
  assert_false(s.contains(1))
  assert_false(s.insert(0))
  assert_false(s.insert(min_i32))
  assert_true(s.remove(min_i32))
  assert_false(s.contains(min_i32))
  assert_false(s.remove(min_i32))
  assert_eq(s.length(), 4)

  let from_it = @flat_map.IntSet::from_iter([10, 20, 30, 20].iter())
  assert_eq(from_it, IntSet([30, 10, 20]))
  let from_arr = @flat_map.IntSet::from_array([1, 2, 3], capacity=64)
  assert_true(from_arr.capacity() >= 64)
  assert_eq(from_arr.length(), 3)
}

///|
test "IntSet reserve, shrink_to_fit, clear, retain, extract_if, drain_into" {
  let s = @flat_map.IntSet([])
  assert_true(s.insert(1))
  assert_true(s.insert(2))
  assert_true(s.insert(3))
  s.reserve(100)
  assert_true(s.capacity() >= 128)
  s.shrink_to_fit()
  assert_eq(s.capacity(), 16)
  // Calling shrink_to_fit when already minimal is a no-op.
  s.shrink_to_fit()
  assert_eq(s.capacity(), 16)

  for i in 0..<40 {
    ignore(s.insert(i))
  }
  assert_eq(s.length(), 40)
  let extracted : Array[Int32] = []
  s.extract_if(fn(k) { k % 3 == 0 }, extracted)
  extracted.sort()
  assert_eq(extracted.length(), 14)
  assert_eq(s.length(), 26)
  for k in extracted {
    assert_false(s.contains(k))
  }

  s.retain(fn(k) { k % 2 == 0 })
  let mut count = 0
  s.each(k => {
    assert_eq(k % 2, 0)
    assert_true(k % 3 != 0)
    count += 1
  })
  assert_eq(count, s.length())

  let via_iter = s.iter().collect()
  via_iter.sort()
  let via_arr = s.to_array()
  via_arr.sort()
  assert_eq(via_iter, via_arr)

  let cap_before = s.capacity()
  let drained : Array[Int32] = []
  s.drain_into(drained)
  drained.sort()
  assert_eq(drained, via_arr)
  assert_eq(s.length(), 0)
  assert_eq(s.capacity(), cap_before)

  assert_true(s.insert(77))
  s.clear()
  assert_true(s.is_empty())
  assert_eq(s.capacity(), cap_before)
  s.shrink_to_fit()
  assert_eq(s.capacity(), 0)
}

///|
test "IntSet set algebra, comparisons, and Debug representation" {
  let empty = @flat_map.IntSet([])
  let a = @flat_map.IntSet([1, 2, 3, 4])
  let b = @flat_map.IntSet([3, 4, 5, 6, 7])
  let c = @flat_map.IntSet([10, 20])

  assert_eq(a.union(b), IntSet([1, 2, 3, 4, 5, 6, 7]))
  assert_eq(a.union(empty), a)
  assert_eq(empty.union(a), a)

  // Cover both self.len <= other.len and self.len > other.len paths.
  assert_eq(a.intersection(b), IntSet([3, 4]))
  assert_eq(b.intersection(a), IntSet([3, 4]))
  assert_eq(a.intersection(empty), empty)
  assert_eq(empty.intersection(a), empty)
  assert_eq(a.intersection(c), empty)
  assert_eq(a.intersection(c).capacity(), 0)

  // Difference with non-empty, empty other, and empty self.
  assert_eq(a.difference(b), IntSet([1, 2]))
  assert_eq(b.difference(a), IntSet([5, 6, 7]))
  assert_eq(a.difference(empty), a)
  assert_eq(empty.difference(a), empty)
  assert_eq(a.difference(a), empty)

  // Cover lazy_set_hint branches: half < 16 (n=4), 16 <= half <= 512 (n=100),
  // and half > 512 (n=1200) plus growth inside insert_unique_hashed.
  let med1 = @flat_map.IntSet([])
  let med2 = @flat_map.IntSet([])
  for i in 0..<100 {
    ignore(med1.insert(i))
    ignore(med2.insert(i))
  }
  let med_inter = med1.intersection(med2)
  assert_eq(med_inter.length(), 100)
  assert_eq(med_inter, med1)

  let big1 = @flat_map.IntSet([], capacity=1200)
  let big2 = @flat_map.IntSet([], capacity=1200)
  for i in 0..<1200 {
    ignore(big1.insert(i))
    ignore(big2.insert(i))
  }
  let big_inter = big1.intersection(big2)
  assert_eq(big_inter.length(), 1200)
  assert_true(big_inter.is_subset(big1))
  let big_diff = big1.difference(c)
  assert_eq(big_diff.length(), 1198)

  // is_subset and is_disjoint.
  assert_true(empty.is_subset(a))
  assert_true(@flat_map.IntSet([1, 3]).is_subset(a))
  assert_false(b.is_subset(a))
  assert_false(@flat_map.IntSet([1, 99]).is_subset(a))
  assert_true(a.is_disjoint(c))
  assert_true(c.is_disjoint(a))
  assert_false(a.is_disjoint(b))
  assert_false(b.is_disjoint(a))

  // Eq and Debug.
  assert_true(a == IntSet([4, 3, 2, 1]))
  assert_false(a == b)
  assert_false(a == IntSet([1, 2, 3, 99]))
  let single = @flat_map.IntSet([42])
  debug_inspect(single, content="<IntSet: [42]>")
}

///|
test "IntSet 10000-step randomized differential test against core Set" {
  let set = @flat_map.IntSet([])
  let ref_set : Set[Int32] = Set([])
  let mut state : UInt32 = 0x13579BDFU
  for step in 0..<10000 {
    state = state ^ (state << 13)
    state = state ^ (state >> 17)
    state = state ^ (state << 5)
    let op = (state % 100U).reinterpret_as_int()
    let key = (state >> 8).reinterpret_as_int() % 256 - 128
    if op < 45 {
      let existed = ref_set.contains(key)
      ref_set.insert(key)
      assert_eq(set.insert(key), !existed)
    } else if op < 75 {
      let existed = ref_set.contains(key)
      ref_set.remove(key)
      assert_eq(set.remove(key), existed)
    } else if op < 97 {
      assert_eq(set.contains(key), ref_set.contains(key))
    } else if step % 500 == 0 {
      set.shrink_to_fit()
    } else {
      set.clear()
      ref_set.clear()
    }
    assert_eq(set.length(), ref_set.length())
  }
  for k in -128..<128 {
    assert_eq(set.contains(k), ref_set.contains(k))
  }
}
