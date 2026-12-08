///|
test "index_set_empty_default_and_constructors" {
  let empty : @index_map.IndexSet[String] = Default::default()
  assert_eq(empty.length(), 0)
  assert_true(empty.is_empty())
  assert_eq(empty.capacity(), 0)
  assert_eq(empty.contains("a"), false)
  assert_eq(empty.get_index_of("a"), None)
  assert_eq(empty.get_index(0), None)
  assert_eq(empty.get_index(-1), None)
  assert_eq(empty.first(), None)
  assert_eq(empty.last(), None)
  assert_eq(empty.pop(), None)
  assert_eq(empty.remove("a"), false)
  assert_eq(empty.swap_remove("a"), false)
  assert_eq(empty.shift_remove("a"), false)
  assert_eq(empty.swap_remove_index(0), None)
  assert_eq(empty.shift_remove_index(0), None)
  empty.clear()
  empty.reserve(0)
  empty.shrink_to_fit()
  empty.sort()
  empty.sort_by((_, _) => 0)
  empty.retain(_ => true)
  let ext : Array[String] = []
  empty.extract_if(_ => true, ext)
  empty.append_to(ext)
  empty.drain_into(ext)
  assert_eq(ext, [])
  assert_eq(empty.to_array(), [])
  assert_eq(empty.iter().collect(), [])
  let mut visited = 0
  empty.each(_ => visited += 1)
  assert_eq(visited, 0)
  debug_inspect(empty, content="<IndexSet: []>")

  // from_array alias with duplicates & capacity, from_iter, order-independent Eq
  let s1 : @index_map.IndexSet[String] = @index_map.IndexSet::from_array(
    ["b", "a", "b", "c"],
    capacity=32,
  )
  assert_eq(s1.length(), 3)
  assert_true(s1.capacity() >= 32)
  assert_eq(s1.to_array(), ["b", "a", "c"])
  let s2 = @index_map.IndexSet::from_iter(["c", "a", "b"].iter())
  assert_eq(s1, s2)
}

///|
test "index_set_core_ops_indexing_sorting_and_filtering" {
  let s : @index_map.IndexSet[String] = IndexSet([])
  assert_true(s.insert("b"))
  assert_eq(s.insert("b"), false)
  assert_eq(s.insert_full("a"), (1, true))
  assert_eq(s.insert_full("a"), (1, false))
  assert_true(s.insert("c"))
  assert_true(s.insert("d"))
  assert_true(s.contains("c"))
  assert_eq(s.get_index_of("c"), Some(2))
  assert_eq(s.get_index(0), Some("b"))
  assert_eq(s.get_index(9), None)
  assert_eq(s.first(), Some("b"))
  assert_eq(s.last(), Some("d"))

  // sort & sort_by
  s.sort()
  assert_eq(s.to_array(), ["a", "b", "c", "d"])
  assert_eq(s.get_index_of("a"), Some(0))
  s.sort_by((x, y) => y.compare(x))
  assert_eq(s.to_array(), ["d", "c", "b", "a"])

  // swap_remove, remove, shift_remove, index removals, pop
  assert_true(s.swap_remove("c"))
  assert_eq(s.to_array(), ["d", "a", "b"])
  assert_true(s.remove("d"))
  assert_eq(s.to_array(), ["b", "a"])
  assert_true(s.insert("e"))
  assert_true(s.insert("f"))
  assert_true(s.shift_remove("a"))
  assert_eq(s.to_array(), ["b", "e", "f"])
  assert_eq(s.swap_remove_index(0), Some("b"))
  assert_eq(s.to_array(), ["f", "e"])
  assert_eq(s.shift_remove_index(0), Some("f"))
  assert_eq(s.to_array(), ["e"])
  assert_eq(s.pop(), Some("e"))
  assert_true(s.is_empty())

  // retain, extract_if (none & matching with write != read), each, append_to, drain_into, shrink_to_fit
  let nums = @index_map.IndexSet([1, 2, 3, 4, 5, 6])
  nums.retain(x => x != 5)
  assert_eq(nums.to_array(), [1, 2, 3, 4, 6])
  let extracted : Array[Int32] = []
  nums.extract_if(_ => false, extracted)
  assert_eq(extracted, [])
  nums.extract_if(x => x == 2 || x == 4, extracted)
  assert_eq(extracted, [2, 4])
  assert_eq(nums.to_array(), [1, 3, 6])

  let mut sum = 0
  nums.each(x => sum += x)
  assert_eq(sum, 10)
  assert_eq(nums.iter().collect(), [1, 3, 6])
  let dst : Array[Int32] = [0]
  nums.append_to(dst)
  assert_eq(dst, [0, 1, 3, 6])

  nums.reserve(64)
  assert_true(nums.capacity() >= 64)
  nums.shrink_to_fit()
  assert_eq(nums.capacity(), 16)

  let drained : Array[Int32] = []
  nums.drain_into(drained)
  assert_eq(drained, [1, 3, 6])
  assert_true(nums.is_empty())
  nums.clear()
  nums.shrink_to_fit()
  assert_eq(nums.capacity(), 0)
}

///|
test "index_set_algebra_cached_hash_paths" {
  let empty : @index_map.IndexSet[Int32] = IndexSet([])
  let a = @index_map.IndexSet([3, 1, 4, 2])
  let b = @index_map.IndexSet([2, 5, 1, 6])
  let c = @index_map.IndexSet([7, 8])

  // union preserves self's order followed by new elements from other
  assert_eq(a.union(b).to_array(), [3, 1, 4, 2, 5, 6])
  assert_eq(empty.union(c).to_array(), [7, 8])
  assert_eq(c.union(empty).to_array(), [7, 8])
  assert_eq(empty.union(empty).to_array(), [])

  // intersection preserves self's order + empty fast paths
  assert_eq(a.intersection(b).to_array(), [1, 2])
  assert_eq(b.intersection(a).to_array(), [2, 1])
  assert_eq(a.intersection(c).to_array(), [])
  assert_eq(empty.intersection(a).to_array(), [])
  assert_eq(a.intersection(empty).to_array(), [])
  // Cover a.len > b.len cap_hint branch
  assert_eq(a.intersection(c).length(), 0)
  let sub = @index_map.IndexSet([1, 4])
  assert_eq(a.intersection(sub).to_array(), [1, 4])

  // difference preserves self's order + empty fast paths
  assert_eq(a.difference(b).to_array(), [3, 4])
  assert_eq(empty.difference(b).to_array(), [])
  assert_eq(a.difference(empty).to_array(), [3, 1, 4, 2])

  // is_subset & is_disjoint (both size orders + true/false)
  assert_true(empty.is_subset(a))
  assert_true(sub.is_subset(a))
  assert_eq(a.is_subset(sub), false)
  assert_eq(a.is_subset(b), false)
  assert_true(a.is_disjoint(c))
  assert_true(c.is_disjoint(a))
  assert_eq(a.is_disjoint(b), false)
  assert_eq(sub.is_disjoint(a), false)
  assert_eq(a.is_disjoint(sub), false)
}

///|
test "index_set_differential_fuzz_5000_steps" {
  fn ref_find(xs : Array[Int32], k : Int32) -> Int32 {
    for i in 0..<xs.length() {
      if xs[i] == k {
        return i
      }
    }
    -1
  }

  let s : @index_map.IndexSet[Int32] = IndexSet([])
  let model : Array[Int32] = []
  let mut rng : UInt32 = 0x9E37_79B9U
  for step in 0..<5000 {
    rng = rng * 1664525U + 1013904223U
    let op = (rng >> 24).reinterpret_as_int() % 10
    let k = ((rng >> 8).reinterpret_as_int() & 0x7FFF) % 40
    if op < 3 {
      let idx = ref_find(model, k)
      let added = s.insert(k)
      if idx >= 0 {
        assert_eq(added, false)
      } else {
        model.push(k)
        assert_true(added)
      }
    } else if op == 3 {
      let idx = ref_find(model, k)
      let (di, added) = s.insert_full(k)
      if idx >= 0 {
        assert_eq(di, idx)
        assert_eq(added, false)
      } else {
        let expected = model.length()
        model.push(k)
        assert_eq(di, expected)
        assert_true(added)
      }
    } else if op == 4 {
      let idx = ref_find(model, k)
      assert_eq(s.contains(k), idx >= 0)
      assert_eq(s.get_index_of(k), if idx >= 0 { Some(idx) } else { None })
    } else if op == 5 {
      let idx = ref_find(model, k)
      let removed = s.swap_remove(k)
      if idx >= 0 {
        let last = model.length() - 1
        if idx < last {
          model[idx] = model[last]
        }
        ignore(model.pop())
        assert_true(removed)
      } else {
        assert_eq(removed, false)
      }
    } else if op == 6 {
      let idx = ref_find(model, k)
      let removed = s.shift_remove(k)
      if idx >= 0 {
        ignore(model.remove(idx))
        assert_true(removed)
      } else {
        assert_eq(removed, false)
      }
    } else if op == 7 {
      assert_eq(s.pop(), model.pop())
    } else if op == 8 && step % 40 == 0 {
      s.sort()
      model.sort()
    } else if op == 9 && step % 120 == 0 {
      s.clear()
      model.clear()
    }
    assert_eq(s.length(), model.length())
    if step % 20 == 0 {
      assert_eq(s.to_array(), model)
    }
  }
  assert_eq(s.to_array(), model)
}
