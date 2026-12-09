///|
fn next_rng(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
test "BTreeMap basic operations, ownership boundary, traits, range, and equality" {
  let def : @btree.BTreeMap[Int32, Int32] = Default::default()
  assert_true(def.is_empty())
  debug_inspect(def, content="<BTreeMap: {}>")

  let empty : @btree.BTreeMap[Int32, Int32] = BTreeMap([])
  assert_true(empty.is_empty())
  assert_eq(empty.min(), None)
  assert_eq(empty.max(), None)
  assert_eq(empty.pop_min(), None)
  assert_eq(empty.pop_max(), None)
  assert_eq(empty.get(1), None)
  assert_eq(empty.remove(1), None)
  assert_eq(empty.range(1, 5).iter().collect(), [])

  let src : FixedArray[(Int32, String)] = [
    (5, "e"),
    (1, "a"),
    (3, "c"),
    (2, "b"),
    (4, "d"),
  ]
  let m = @btree.BTreeMap(src)
  src[0] = (999, "mutated")
  assert_eq(m.get(999), None)
  assert_eq(m.min(), Some((1, "a")))
  assert_eq(m.max(), Some((5, "e")))
  assert_eq(m.keys().collect(), [1, 2, 3, 4, 5])
  assert_eq(m.values().collect(), ["a", "b", "c", "d", "e"])
  assert_eq(m.iter().count(), 5)
  assert_eq(m.range(2, 4).iter().collect(), [(2, "b"), (3, "c"), (4, "d")])
  assert_eq(m.range(4, 2).iter().collect(), [])
  debug_inspect(
    @btree.BTreeMap([(2, "b"), (1, "a")]),
    content="<BTreeMap: { 1: \"a\", 2: \"b\" }>",
  )

  let m2 = @btree.BTreeMap::from_iter(m.to_array().iter())
  assert_true(m == m2)
  ignore(m2.set(3, "C"))
  assert_false(m == m2)
  ignore(m2.remove(3))
  assert_false(m == m2)
  m2.clear()
  assert_true(m2.is_empty())
}

///|
test "BTreeMap 15000-step randomized differential test against SortedMap" {
  let rng = Ref(0x3141592653589793UL)
  let bt : @btree.BTreeMap[Int32, Int32] = BTreeMap([])
  let ref_map : @sorted_map.SortedMap[Int32, Int32] = SortedMap([])
  for step in 0..<15000 {
    let op = (next_rng(rng) % 12UL).to_int()
    let key = (next_rng(rng) % 400UL).to_int()
    match op {
      0 | 1 | 2 | 3 => {
        let prev = ref_map.get(key)
        ref_map.set(key, step)
        assert_eq(bt.set(key, step), prev)
      }
      4 | 5 | 6 => {
        let prev = ref_map.get(key)
        ref_map.remove(key)
        assert_eq(bt.remove(key), prev)
      }
      7 => {
        assert_eq(bt.get(key), ref_map.get(key))
        assert_eq(bt.contains(key), ref_map.contains(key))
      }
      8 =>
        if !ref_map.is_empty() {
          let all = ref_map.to_array()
          let first = all[0]
          let last = all[all.length() - 1]
          assert_eq(bt.min(), Some(first))
          assert_eq(bt.max(), Some(last))
          if (step & 1) == 0 {
            ref_map.remove(first.0)
            assert_eq(bt.pop_min(), Some(first))
          } else {
            ref_map.remove(last.0)
            assert_eq(bt.pop_max(), Some(last))
          }
        }
      9 => {
        let a = (next_rng(rng) % 400UL).to_int()
        let b = (next_rng(rng) % 400UL).to_int()
        let (lo, hi) = if a <= b { (a, b) } else { (b, a) }
        let exp : Array[(Int32, Int32)] = []
        for k, v in ref_map {
          if k >= lo && k <= hi {
            exp.push((k, v))
          }
        }
        assert_eq(bt.range(lo, hi).iter().collect(), exp)
      }
      10 =>
        if step % 400 == 0 {
          let rem = (next_rng(rng) % 3UL).to_int()
          bt.retain((k, _) => k % 3 != rem)
          let del : Array[Int32] = []
          for k, _ in ref_map {
            if k % 3 == rem {
              del.push(k)
            }
          }
          for k in del {
            ref_map.remove(k)
          }
        }
      _ =>
        if step % 2500 == 0 {
          bt.clear()
          ref_map.clear()
        }
    }
    assert_eq(bt.length(), ref_map.length())
    assert_eq(bt.is_empty(), ref_map.is_empty())
    if step % 500 == 0 {
      assert_eq(bt.to_array(), ref_map.to_array())
    }
  }
}

///|
test "BTreeSet operations, ownership, traits, and set algebra" {
  let def : @btree.BTreeSet[Int32] = Default::default()
  assert_true(def.is_empty())
  debug_inspect(def, content="<BTreeSet: []>")

  let empty : @btree.BTreeSet[Int32] = BTreeSet([])
  assert_true(empty.is_empty())
  assert_eq(empty.min(), None)
  assert_eq(empty.max(), None)
  assert_eq(empty.pop_min(), None)
  assert_eq(empty.pop_max(), None)

  let src : FixedArray[Int32] = [4, 2, 1, 3, 2]
  let s1 = @btree.BTreeSet(src)
  src[0] = 999
  assert_eq(s1.to_array(), [1, 2, 3, 4])
  debug_inspect(s1, content="<BTreeSet: [1, 2, 3, 4]>")
  assert_false(s1.insert(2))
  assert_true(s1.insert(5))
  assert_true(s1.remove(5))
  assert_false(s1.remove(5))
  assert_eq(s1.min(), Some(1))
  assert_eq(s1.max(), Some(4))
  assert_eq(s1.range(2, 3).collect(), [2, 3])
  assert_eq(s1.pop_min(), Some(1))
  assert_eq(s1.pop_max(), Some(4))
  assert_eq(s1.to_array(), [2, 3])

  let s2 = @btree.BTreeSet::from_iter([3, 4, 5].iter())
  assert_eq(s1.union(s2).to_array(), [2, 3, 4, 5])
  assert_eq(s1.intersection(s2).to_array(), [3])
  assert_eq(s1.difference(s2).to_array(), [2])
  assert_true(s1.is_subset(s1.union(s2)))
  assert_false(s1.union(s2).is_subset(s1))
  assert_false(s1.is_subset(s2))
  assert_false(s1.is_disjoint(s2))
  assert_true(s1.is_disjoint(BTreeSet([9, 10])))
  s2.retain(x => x >= 4)
  assert_true(s2 == BTreeSet([4, 5]))
  s2.clear()
  assert_true(s2.is_empty())
}

///|
test "BTreeMap/BTreeSet OCaml change/update, Go append_to/range_into, and Rust extract_if" {
  let m : @btree.BTreeMap[Int32, Int32] = BTreeMap([])
  // Empty root: None -> no-op, Some -> create root, plus get_or_init hit/miss.
  m.change(1, _ => None)
  assert_true(m.is_empty())
  assert_eq(m.get_or_init(1, () => 10), 10)
  assert_eq(m.get_or_init(1, () => 999), 10)
  assert_eq(m.get(1), Some(10))
  // Single-node leaf: absent->None, present->Some, present->None.
  m.change(2, _ => None)
  m.change(1, prev => Some(prev.unwrap_or(0) + 5))
  assert_eq(m.get(1), Some(15))
  m.change(1, _ => None)
  assert_true(m.is_empty())

  // Multi-level tree (>200 keys) exercising internal splits, updates, absent no-ops, and internal/leaf deletes via change.
  let ref_map : @sorted_map.SortedMap[Int32, Int32] = SortedMap([])
  for i in 0..<260 {
    m.change(i, prev => Some(prev.unwrap_or(0) + i))
    ref_map.set(i, i)
  }
  // Absent no-op on deep tree.
  m.change(999, _ => None)
  // Update internal + leaf keys in place.
  for i in 0..<260 {
    if i % 7 == 0 {
      m.change(i, prev => Some(prev.unwrap_or(0) + 1000))
      ref_map.set(i, i + 1000)
    }
  }
  // Delete internal + leaf keys via change(..., _ => None).
  for i in 0..<200 {
    m.change(i, _ => None)
    ref_map.remove(i)
  }
  assert_eq(m.to_array(), ref_map.to_array())

  // Go range_into / append_to + Rust extract_if.
  let rbuf : Array[(Int32, Int32)] = []
  m.range_into(210, 212, rbuf)
  assert_eq(rbuf, [(210, 1210), (211, 211), (212, 212)])
  let extracted : Array[(Int32, Int32)] = []
  m.extract_if((k, _) => k >= 250, extracted)
  assert_eq(extracted.length(), 10)
  assert_eq(m.length(), 50)
  let all_buf : Array[(Int32, Int32)] = []
  m.append_to(all_buf)
  assert_eq(all_buf.length(), 50)
  let visited : Array[(Int32, Int32)] = []
  m.each((k, v) => visited.push((k, v)))
  assert_eq(visited, all_buf)
  let drained : Array[(Int32, Int32)] = []
  m.drain_into(drained)
  assert_eq(drained, all_buf)
  assert_true(m.is_empty())
  let empty_drain : Array[(Int32, Int32)] = []
  m.drain_into(empty_drain)
  assert_eq(empty_drain, [])
  let mut empty_visited = 0
  m.each((_, _) => empty_visited += 1)
  assert_eq(empty_visited, 0)

  // BTreeSet append_to, range_into, extract_if.
  let s = @btree.BTreeSet([1, 2, 3, 4, 5, 6])
  let s_range : Array[Int32] = []
  s.range_into(2, 4, s_range)
  assert_eq(s_range, [2, 3, 4])
  let s_ext : Array[Int32] = []
  s.extract_if(k => k % 2 == 0, s_ext)
  assert_eq(s_ext, [2, 4, 6])
  let s_rest : Array[Int32] = []
  s.append_to(s_rest)
  assert_eq(s_rest, [1, 3, 5])
  let s_visited : Array[Int32] = []
  s.each(k => s_visited.push(k))
  assert_eq(s_visited, [1, 3, 5])
  let s_drained : Array[Int32] = []
  s.drain_into(s_drained)
  assert_eq(s_drained, [1, 3, 5])
  assert_true(s.is_empty())
  let s_empty : Array[Int32] = []
  s.drain_into(s_empty)
  assert_eq(s_empty, [])

  // Multi-level range_into across internal node separators and empty/inverted ranges.
  let deep : @btree.BTreeMap[Int32, Int32] = BTreeMap([])
  for i in 0..<300 {
    ignore(deep.set(i, i * 10))
  }
  let wide : Array[(Int32, Int32)] = []
  deep.range_into(15, 240, wide)
  let expected : Array[(Int32, Int32)] = []
  for k, v in deep.range(15, 240) {
    expected.push((k, v))
  }
  assert_eq(wide, expected)
  assert_eq(wide.length(), 226)
  let empty_r : Array[(Int32, Int32)] = []
  deep.range_into(200, 100, empty_r)
  assert_eq(empty_r, [])
}

///|
suberror BTreeTestBoom {
  Boom
}

///|
test "BTreeMap/BTreeSet extract_if rollback, skewed set ops, and direct keys/values iter" {
  // BTreeMap::extract_if rollback when predicate raises.
  let m = @btree.BTreeMap([(1, 10), (2, 20), (3, 30), (4, 40)])
  let dst : Array[(Int32, Int32)] = [(0, 0)]
  let mut caught = false
  m.extract_if(
    (k, _) => {
      if k == 3 {
        raise BTreeTestBoom::Boom
      }
      k % 2 == 0
    },
    dst,
  ) catch {
    Boom => caught = true
  }
  assert_true(caught)
  assert_eq(dst, [(0, 0)])
  assert_eq(m.to_array(), [(1, 10), (2, 20), (3, 30), (4, 40)])

  // BTreeSet::extract_if rollback when predicate raises.
  let s = @btree.BTreeSet([1, 2, 3, 4])
  let sdst : Array[Int32] = [99]
  let mut scaught = false
  s.extract_if(
    k => {
      if k == 3 {
        raise BTreeTestBoom::Boom
      }
      k % 2 == 0
    },
    sdst,
  ) catch {
    Boom => scaught = true
  }
  assert_true(scaught)
  assert_eq(sdst, [99])
  assert_eq(s.to_array(), [1, 2, 3, 4])

  // Skewed BTreeSet intersection & is_disjoint (both self <= other and self > other).
  let big = @btree.BTreeSet([1, 2, 3, 4, 5, 6, 7, 8])
  let small = @btree.BTreeSet([3, 7])
  let disjoint_small = @btree.BTreeSet([9, 10])
  assert_eq(big.intersection(small).to_array(), [3, 7])
  assert_eq(small.intersection(big).to_array(), [3, 7])
  assert_false(big.is_disjoint(small))
  assert_true(big.is_disjoint(disjoint_small))
  assert_true(disjoint_small.is_disjoint(big))

  // Direct cursor-stack keys() / values() on empty and multi-level tree.
  let empty_m : @btree.BTreeMap[Int32, Int32] = BTreeMap([])
  assert_eq(empty_m.keys().collect(), [])
  assert_eq(empty_m.values().collect(), [])
  let deep : @btree.BTreeMap[Int32, Int32] = BTreeMap([])
  for i in 0..<200 {
    ignore(deep.set(i, i * 3))
  }
  let ks = deep.keys().collect()
  let vs = deep.values().collect()
  assert_eq(ks.length(), 200)
  assert_eq(vs.length(), 200)
  assert_eq(ks[0], 0)
  assert_eq(ks[199], 199)
  assert_eq(vs[0], 0)
  assert_eq(vs[199], 597)
}
