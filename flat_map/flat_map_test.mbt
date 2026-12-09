///|
fn next_rng(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
test "FlatHashMap basic operations, ownership boundary, traits, and iterators" {
  let def : @flat_map.FlatHashMap[Int32, Int32] = Default::default()
  assert_true(def.is_empty())
  debug_inspect(def, content="<FlatHashMap: {}>")

  let empty : @flat_map.FlatHashMap[Int32, Int32] = FlatHashMap([])
  assert_true(empty.is_empty())
  assert_eq(empty.capacity(), 0)
  assert_false(empty.contains(1))
  assert_eq(empty.get(1), None)
  assert_eq(empty.remove(1), None)
  empty.clear()
  empty.reserve(0)
  empty.shrink_to_fit()

  let pairs : FixedArray[(Int32, String)] = [(1, "a"), (2, "b"), (3, "c")]
  let m = @flat_map.FlatHashMap(pairs)
  pairs[0] = (99, "mutated")
  assert_eq(m.get(1), Some("a"))
  assert_eq(m.get(99), None)
  assert_true(m.contains(2))
  assert_eq(m.set(4, "d"), None)
  assert_eq(m.get_or_init(4, () => "unused"), "d")
  assert_eq(m.get_or_init(5, () => "e"), "e")
  assert_eq(m.set(5, "E"), Some("e"))
  assert_eq(m.length(), 5)

  let single = @flat_map.FlatHashMap([(7, "seven")])
  debug_inspect(single, content="<FlatHashMap: { 7: \"seven\" }>")

  let from_it = @flat_map.FlatHashMap::from_iter(m.to_array().iter())
  assert_true(m == from_it)
  ignore(from_it.set(5, "DIFF"))
  assert_false(m == from_it)
  ignore(from_it.remove(5))
  assert_false(m == from_it)

  assert_eq(m.iter().count(), 5)
  assert_eq(m.keys().count(), 5)
  assert_eq(m.values().count(), 5)
  m.retain((k, _) => k <= 2)
  assert_eq(m.length(), 2)
  m.reserve(100)
  assert_true(m.capacity() >= 128)
  m.shrink_to_fit()
  assert_eq(m.capacity(), 16)
  m.clear()
  assert_true(m.is_empty())
  m.shrink_to_fit()
  assert_eq(m.capacity(), 0)
}

///|
test "FlatHashMap 15000-step randomized differential test against Map" {
  let rng = Ref(0xCAFE0123456789ABUL)
  let fm : @flat_map.FlatHashMap[Int32, Int32] = FlatHashMap([])
  let ref_map : Map[Int32, Int32] = Map([])
  for step in 0..<15000 {
    let op = (next_rng(rng) % 12UL).to_int()
    let key = (next_rng(rng) % 256UL).to_int()
    match op {
      0 | 1 | 2 | 3 => {
        let prev_ref = ref_map.get(key)
        ref_map[key] = step
        assert_eq(fm.set(key, step), prev_ref)
      }
      4 => {
        let existed = ref_map.contains(key)
        if !existed {
          ref_map[key] = step
        }
        fm.change(key, prev => {
          match prev {
            Some(_) => prev
            None => Some(step)
          }
        })
        assert_eq(fm.get(key), ref_map.get(key))
      }
      5 => {
        let exp = match ref_map.get(key) {
          Some(v) => v
          None => {
            ref_map[key] = step + 1
            step + 1
          }
        }
        assert_eq(fm.get_or_init(key, () => step + 1), exp)
      }
      6 | 7 | 8 => {
        let prev_ref = ref_map.get(key)
        ref_map.remove(key)
        assert_eq(fm.remove(key), prev_ref)
      }
      9 => {
        assert_eq(fm.get(key), ref_map.get(key))
        assert_eq(fm.contains(key), ref_map.contains(key))
      }
      10 =>
        if step % 300 == 0 {
          let mod_keep = (next_rng(rng) % 3UL).to_int()
          fm.retain((k, _) => k % 3 != mod_keep)
          let to_del : Array[Int32] = []
          for k, _ in ref_map {
            if k % 3 == mod_keep {
              to_del.push(k)
            }
          }
          for k in to_del {
            ref_map.remove(k)
          }
          fm.shrink_to_fit()
        }
      _ =>
        if step % 1500 == 0 {
          fm.clear()
          ref_map.clear()
        }
    }
    assert_eq(fm.length(), ref_map.length())
    assert_eq(fm.is_empty(), ref_map.is_empty())
    if step % 500 == 0 {
      let mut count = 0
      for k, v in fm.iter2() {
        assert_eq(ref_map.get(k), Some(v))
        count += 1
      }
      assert_eq(count, ref_map.length())
    }
  }
}

///|
test "FlatHashSet operations, traits, and differential test" {
  let def : @flat_map.FlatHashSet[Int32] = Default::default()
  assert_true(def.is_empty())
  debug_inspect(def, content="<FlatHashSet: []>")

  let src : FixedArray[Int32] = [1, 2, 3, 2]
  let s1 = @flat_map.FlatHashSet(src)
  src[0] = 99
  assert_eq(s1.length(), 3)
  assert_false(s1.contains(99))
  assert_true(s1.contains(1))
  assert_false(s1.insert(2))
  assert_true(s1.insert(4))
  assert_true(s1.remove(4))
  assert_false(s1.remove(4))
  s1.reserve(32)
  assert_true(s1.capacity() >= 32)

  let single = @flat_map.FlatHashSet([42])
  debug_inspect(single, content="<FlatHashSet: [42]>")

  let s2 = @flat_map.FlatHashSet::from_iter([2, 3, 4, 5].iter())
  let u = s1.union(s2)
  assert_eq(u.length(), 5)
  assert_eq(s1.intersection(s2).length(), 2)
  assert_eq(s2.intersection(s1).length(), 2)
  assert_eq(s1.difference(s2).to_array(), [1])
  assert_true(s1.is_subset(u))
  assert_false(u.is_subset(s1))
  assert_false(s1.is_subset(s2))
  assert_false(s1.is_disjoint(s2))
  assert_false(s2.is_disjoint(s1))
  let s3 = @flat_map.FlatHashSet([10, 20])
  assert_true(s1.is_disjoint(s3))
  assert_true(s3.is_disjoint(s1))
  s2.retain(x => x <= 3)
  assert_true(s2 == FlatHashSet([2, 3]))
  s2.clear()
  assert_true(s2.is_empty())
}

///|
test "SortedFlatMap operations, ownership, traits, and 4000-step differential test" {
  let def : @flat_map.SortedFlatMap[Int32, Int32] = Default::default()
  assert_true(def.is_empty())
  debug_inspect(def, content="<SortedFlatMap: {}>")

  let empty : @flat_map.SortedFlatMap[Int32, Int32] = SortedFlatMap(
    [],
    capacity=-1,
  )
  assert_true(empty.is_empty())
  assert_eq(empty.min(), None)
  assert_eq(empty.max(), None)
  assert_eq(empty.get(1), None)
  assert_eq(empty.remove(1), None)

  let sorted_src : FixedArray[(Int32, Int32)] = [
    (1, 10),
    (2, 20),
    (2, 22),
    (5, 50),
    (3, 30),
  ]
  let sm = @flat_map.SortedFlatMap::from_sorted_array(sorted_src)
  sorted_src[0] = (999, 999)
  assert_eq(sm.to_array(), [(1, 10), (2, 22), (3, 30), (5, 50)])
  assert_eq(sm.min(), Some((1, 10)))
  assert_eq(sm.max(), Some((5, 50)))
  assert_eq(sm.lower_bound(3), 2)
  assert_eq(sm.upper_bound(3), 3)
  let ranged : Array[(Int32, Int32)] = []
  for k, v in sm.range(2, 4) {
    ranged.push((k, v))
  }
  assert_eq(ranged, [(2, 22), (3, 30)])
  assert_eq(sm.range(5, 1).iter().collect(), [])
  assert_eq(sm.iter().count(), 4)
  assert_eq(sm.keys().collect(), [1, 2, 3, 5])
  assert_eq(sm.values().collect(), [10, 22, 30, 50])
  let sm2 = @flat_map.SortedFlatMap(sm.to_array(), capacity=10)
  assert_true(sm == sm2)
  sm2.clear()
  assert_true(sm2.is_empty())

  // Differential test against Map[Int32, Int32].
  let rng = Ref(0xFEDCBA9876543210UL)
  let flat : @flat_map.SortedFlatMap[Int32, Int32] = SortedFlatMap([])
  let ref_map : Map[Int32, Int32] = Map([])
  for step in 0..<4000 {
    let op = (next_rng(rng) % 6UL).to_int()
    let key = (next_rng(rng) % 100UL).to_int()
    match op {
      0 | 1 | 2 => {
        let prev = ref_map.get(key)
        ref_map[key] = step
        assert_eq(flat.set(key, step), prev)
      }
      3 | 4 => {
        let prev = ref_map.get(key)
        ref_map.remove(key)
        assert_eq(flat.remove(key), prev)
      }
      _ => {
        assert_eq(flat.get(key), ref_map.get(key))
        assert_eq(flat.contains(key), ref_map.contains(key))
      }
    }
    assert_eq(flat.length(), ref_map.length())
    if step % 200 == 0 {
      let keys = ref_map.keys().collect()
      keys.sort()
      let mut i = 0
      for k, v in flat.iter2() {
        assert_eq(k, keys[i])
        assert_eq(Some(v), ref_map.get(k))
        i += 1
      }
      assert_eq(i, keys.length())
    }
  }
}

///|
test "FlatHashMap/FlatHashSet/SortedFlatMap OCaml change/update, Go append_to/range_into, and Rust extract_if" {
  // FlatHashMap: change (absent->None, absent->Some, present->Some, present->None), update, extract_if, append_to.
  let fm : @flat_map.FlatHashMap[Int32, Int32] = FlatHashMap([])
  fm.change(1, prev => {
    assert_eq(prev, None)
    None
  })
  assert_true(fm.is_empty())
  for i in 0..<20 {
    fm.change(i, prev => Some(prev.unwrap_or(0) + i))
  }
  fm.change(5, prev => Some(prev.unwrap_or(0) + 100))
  assert_eq(fm.get(5), Some(105))
  fm.change(5, _ => None)
  assert_eq(fm.get(5), None)
  // Trigger insert-on-deleted-slot vs empty-slot path via change.
  fm.change(5, _ => Some(55))
  assert_eq(fm.get(5), Some(55))

  let extracted : Array[(Int32, Int32)] = []
  fm.extract_if((k, _) => k % 2 == 0, extracted)
  assert_eq(extracted.length(), 10)
  assert_eq(fm.length(), 10)
  let buf : Array[(Int32, Int32)] = []
  fm.append_to(buf)
  assert_eq(buf.length(), 10)
  let fm_each : Array[(Int32, Int32)] = []
  fm.each((k, v) => fm_each.push((k, v)))
  assert_eq(fm_each, buf)
  let fm_drained : Array[(Int32, Int32)] = []
  fm.drain_into(fm_drained)
  assert_eq(fm_drained, buf)
  assert_true(fm.is_empty())
  let fm_empty_drain : Array[(Int32, Int32)] = []
  fm.drain_into(fm_empty_drain)
  assert_eq(fm_empty_drain, [])

  // FlatHashSet: extract_if + append_to + each + drain_into.
  let fs = @flat_map.FlatHashSet([1, 2, 3, 4, 5, 6])
  let removed_set : Array[Int32] = []
  fs.extract_if(k => k > 3, removed_set)
  removed_set.sort()
  assert_eq(removed_set, [4, 5, 6])
  let rest_set : Array[Int32] = []
  fs.append_to(rest_set)
  rest_set.sort()
  assert_eq(rest_set, [1, 2, 3])
  let fs_each : Array[Int32] = []
  fs.each(k => fs_each.push(k))
  fs_each.sort()
  assert_eq(fs_each, [1, 2, 3])
  let fs_drained : Array[Int32] = []
  fs.drain_into(fs_drained)
  fs_drained.sort()
  assert_eq(fs_drained, [1, 2, 3])
  assert_true(fs.is_empty())
  let fs_empty_drain : Array[Int32] = []
  fs.drain_into(fs_empty_drain)
  assert_eq(fs_empty_drain, [])

  // SortedFlatMap: from_iter, get_or_init, change, retain, extract_if, range_into, append_to, each, drain_into.
  let sm : @flat_map.SortedFlatMap[Int32, Int32] = @flat_map.SortedFlatMap::from_iter(
    [(4, 40), (5, 50)].iter(),
  )
  assert_eq(sm.get_or_init(4, () => 999), 40)
  assert_eq(sm.get_or_init(6, () => 60), 60)
  sm.change(10, _ => None)
  sm.change(2, prev => Some(prev.unwrap_or(0) + 20))
  sm.change(1, prev => Some(prev.unwrap_or(0) + 10))
  sm.change(3, prev => Some(prev.unwrap_or(0) + 30))
  sm.change(2, prev => Some(prev.unwrap_or(0) + 2))
  assert_eq(sm.get(2), Some(22))
  sm.change(1, _ => None)
  sm.retain((k, _) => k != 3 && k <= 5)
  assert_eq(sm.to_array(), [(2, 22), (4, 40), (5, 50)])
  let sm_ext : Array[(Int32, Int32)] = []
  sm.extract_if((k, _) => k == 4, sm_ext)
  assert_eq(sm_ext, [(4, 40)])
  assert_eq(sm.to_array(), [(2, 22), (5, 50)])
  let rbuf : Array[(Int32, Int32)] = []
  sm.range_into(2, 5, rbuf)
  assert_eq(rbuf, [(2, 22), (5, 50)])
  sm.append_to(rbuf)
  assert_eq(rbuf, [(2, 22), (5, 50), (2, 22), (5, 50)])
  let sm_each : Array[(Int32, Int32)] = []
  sm.each((k, v) => sm_each.push((k, v)))
  assert_eq(sm_each, [(2, 22), (5, 50)])
  let sm_drained : Array[(Int32, Int32)] = []
  sm.drain_into(sm_drained)
  assert_eq(sm_drained, [(2, 22), (5, 50)])
  assert_true(sm.is_empty())
  let sm_empty_drain : Array[(Int32, Int32)] = []
  sm.drain_into(sm_empty_drain)
  assert_eq(sm_empty_drain, [])

  // Edge cases: negative capacity clamp, empty FlatHashSet::clear, removing
  // last SortedFlatMap element, and equal-length inequality comparison.
  let neg_sm : @flat_map.SortedFlatMap[Int32, Int32] = SortedFlatMap(
    [],
    capacity=-5,
  )
  assert_true(neg_sm.is_empty())
  ignore(neg_sm.set(1, 10))
  assert_eq(neg_sm.remove(1), Some(10))
  assert_true(neg_sm.is_empty())
  let empty_set : @flat_map.FlatHashSet[Int32] = FlatHashSet([])
  empty_set.clear()
  assert_true(empty_set.is_empty())
  assert_false(@flat_map.SortedFlatMap([(1, 10)]) == SortedFlatMap([(1, 20)]))
  assert_false(@flat_map.SortedFlatMap([(1, 10)]) == SortedFlatMap([(2, 10)]))
}

///|
suberror FlatMapTestBoom {
  Boom
}

///|
test "FlatHashSet shrink_to_fit, callback re-entrancy, and SortedFlatMap error safety" {
  // FlatHashSet::shrink_to_fit
  let hs : @flat_map.FlatHashSet[Int32] = FlatHashSet([], capacity=128)
  for i in 0..<20 {
    ignore(hs.insert(i))
  }
  assert_true(hs.capacity() >= 128)
  hs.shrink_to_fit()
  assert_eq(hs.capacity(), 32)
  assert_eq(hs.length(), 20)
  hs.clear()
  hs.shrink_to_fit()
  assert_eq(hs.capacity(), 0)

  // FlatHashMap callback re-entrancy: get_or_init + change + retain + extract_if.
  let fm : @flat_map.FlatHashMap[Int32, Int32] = FlatHashMap([(1, 10), (2, 20)])
  let v = fm.get_or_init(3, () => {
    for i in 100..<140 {
      ignore(fm.set(i, i))
    }
    30
  })
  assert_eq(v, 30)
  assert_eq(fm.get(3), Some(30))
  fm.change(1, prev => {
    for i in 200..<260 {
      ignore(fm.set(i, i))
    }
    Some(prev.unwrap_or(0) + 1)
  })
  assert_eq(fm.get(1), Some(11))
  fm.change(2, _ => {
    ignore(fm.set(300, 300))
    None
  })
  assert_eq(fm.get(2), None)
  fm.change(4, _ => {
    ignore(fm.set(301, 301))
    Some(40)
  })
  assert_eq(fm.get(4), Some(40))
  fm.retain((k, _) => {
    if k == 1 {
      fm.clear()
      fm.shrink_to_fit()
    }
    false
  })
  assert_true(fm.is_empty())
  ignore(fm.set(1, 10))
  ignore(fm.set(2, 20))
  let fext : Array[(Int32, Int32)] = []
  fm.extract_if(
    (_, _) => {
      fm.clear()
      fm.shrink_to_fit()
      true
    },
    fext,
  )
  assert_true(fm.is_empty())
  let hs2 = @flat_map.FlatHashSet([1, 2, 3])
  let hsext : Array[Int32] = []
  hs2.extract_if(
    _ => {
      hs2.clear()
      hs2.shrink_to_fit()
      true
    },
    hsext,
  )
  assert_true(hs2.is_empty())

  // IntMap callback re-entrancy.
  let im = @flat_map.IntMap([(1, 10), (2, 20)])
  assert_eq(
    im.get_or_init(3, () => {
      for i in 100..<140 {
        ignore(im.set(i, i))
      }
      30
    }),
    30,
  )
  assert_eq(im.get(3), Some(30))
  im.change(1, prev => {
    ignore(im.set(200, 200))
    Some(prev.unwrap_or(0) + 1)
  })
  assert_eq(im.get(1), Some(11))
  im.change(2, _ => {
    ignore(im.set(201, 201))
    None
  })
  assert_eq(im.get(2), None)
  im.change(4, _ => {
    ignore(im.set(202, 202))
    Some(40)
  })
  assert_eq(im.get(4), Some(40))
  im.retain((_, _) => {
    im.clear()
    im.shrink_to_fit()
    false
  })
  assert_true(im.is_empty())
  ignore(im.set(1, 10))
  let iext : Array[(Int32, Int32)] = []
  im.extract_if(
    (_, _) => {
      im.clear()
      im.shrink_to_fit()
      true
    },
    iext,
  )
  assert_true(im.is_empty())

  // IntSet re-entrant retain/extract_if.
  let iset = @flat_map.IntSet([1, 2, 3])
  iset.retain(_ => {
    iset.clear()
    iset.shrink_to_fit()
    false
  })
  assert_true(iset.is_empty())
  ignore(iset.insert(1))
  let isext : Array[Int32] = []
  iset.extract_if(
    _ => {
      iset.clear()
      iset.shrink_to_fit()
      true
    },
    isext,
  )
  assert_true(iset.is_empty())

  // SortedFlatMap re-entrancy + raising retain/extract_if backshift.
  let sm = @flat_map.SortedFlatMap([(2, 20), (4, 40)])
  assert_eq(
    sm.get_or_init(3, () => {
      ignore(sm.set(1, 10))
      30
    }),
    30,
  )
  assert_eq(sm.to_array(), [(1, 10), (2, 20), (3, 30), (4, 40)])
  sm.change(2, prev => {
    ignore(sm.set(0, 0))
    Some(prev.unwrap_or(0) + 2)
  })
  assert_eq(sm.get(2), Some(22))
  sm.change(3, _ => {
    ignore(sm.set(-1, -1))
    None
  })
  assert_eq(sm.get(3), None)
  sm.change(5, _ => {
    ignore(sm.set(-2, -2))
    Some(50)
  })
  assert_eq(sm.get(5), Some(50))

  // SortedFlatMap::retain raising predicate preserves sorted invariant & untested suffix.
  let sm2 = @flat_map.SortedFlatMap([
    (1, 10),
    (2, 20),
    (3, 30),
    (4, 40),
    (5, 50),
  ])
  let mut caught_ret = false
  sm2.retain((k, _) => {
    if k == 3 {
      raise FlatMapTestBoom::Boom
    }
    k % 2 == 1
  }) catch {
    Boom => caught_ret = true
  }
  assert_true(caught_ret)
  assert_eq(sm2.to_array(), [(1, 10), (3, 30), (4, 40), (5, 50)])

  // SortedFlatMap::extract_if raising predicate preserves sorted invariant & untested suffix.
  let sm3 = @flat_map.SortedFlatMap([
    (1, 10),
    (2, 20),
    (3, 30),
    (4, 40),
    (5, 50),
  ])
  let ext3 : Array[(Int32, Int32)] = []
  let mut caught_ext = false
  sm3.extract_if(
    (k, _) => {
      if k == 3 {
        raise FlatMapTestBoom::Boom
      }
      k % 2 == 0
    },
    ext3,
  ) catch {
    Boom => caught_ext = true
  }
  assert_true(caught_ext)
  assert_eq(ext3, [(2, 20)])
  assert_eq(sm3.to_array(), [(1, 10), (3, 30), (4, 40), (5, 50)])
}
