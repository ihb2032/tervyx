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

  let empty : @btree.BTreeMap[Int32, Int32] = @btree.BTreeMap([])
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
  let bt : @btree.BTreeMap[Int32, Int32] = @btree.BTreeMap([])
  let ref_map : @sorted_map.SortedMap[Int32, Int32] = @sorted_map.SortedMap([])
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

  let empty : @btree.BTreeSet[Int32] = @btree.BTreeSet([])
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
  assert_true(s1.is_disjoint(@btree.BTreeSet([9, 10])))
  s2.retain(x => x >= 4)
  assert_true(s2 == @btree.BTreeSet([4, 5]))
  s2.clear()
  assert_true(s2.is_empty())
}
