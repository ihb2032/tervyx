///|
#derive(Eq)
priv struct CollideKey {
  id : Int32
}

///|
impl Hash for CollideKey with fn hash_combine(_self, hasher) {
  hasher.combine_int(13)
}

///|
test "index_map_empty_default_and_constructors" {
  let empty : @index_map.IndexMap[String, Int32] = Default::default()
  assert_eq(empty.length(), 0)
  assert_true(empty.is_empty())
  assert_eq(empty.capacity(), 0)
  assert_eq(empty.contains("a"), false)
  assert_eq(empty.get("a"), None)
  assert_eq(empty.get_index_of("a"), None)
  assert_eq(empty.get_full("a"), None)
  assert_eq(empty.get_index(0), None)
  assert_eq(empty.get_index(-1), None)
  assert_eq(empty.set_index(0, 1), None)
  assert_eq(empty.first(), None)
  assert_eq(empty.last(), None)
  assert_eq(empty.pop(), None)
  assert_eq(empty.swap_remove("a"), None)
  assert_eq(empty.shift_remove("a"), None)
  assert_eq(empty.swap_remove_index(0), None)
  assert_eq(empty.shift_remove_index(0), None)
  empty.clear()
  empty.reserve(0)
  empty.reserve(-5)
  empty.shrink_to_fit()
  empty.sort_keys()
  empty.sort_by((_, _, _, _) => 0)
  empty.retain((_, _) => true)
  let ext : Array[(String, Int32)] = []
  empty.extract_if((_, _) => true, ext)
  empty.append_to(ext)
  empty.drain_into(ext)
  assert_eq(ext, [])
  assert_eq(empty.to_array(), [])
  assert_eq(empty.iter().collect(), [])
  assert_eq(empty.iter2().iter().collect(), [])
  assert_eq(empty.keys().collect(), [])
  assert_eq(empty.values().collect(), [])
  let mut visited = 0
  empty.each((_, _) => visited += 1)
  assert_eq(visited, 0)
  debug_inspect(empty, content="<IndexMap: []>")

  // Empty change None -> None and None -> Some
  empty.change("x", _ => None)
  assert_true(empty.is_empty())
  empty.change("x", _ => Some(10))
  assert_eq(empty.to_array(), [("x", 10)])

  // Constructor with duplicate keys, capacity override, from_array alias, and from_iter
  let m1 : @index_map.IndexMap[String, Int32] = @index_map.IndexMap::from_array(
    [("a", 1), ("b", 2), ("a", 10)],
    capacity=32,
  )
  assert_eq(m1.length(), 2)
  assert_true(m1.capacity() >= 32)
  assert_eq(m1.to_array(), [("a", 10), ("b", 2)])
  let m2 = @index_map.IndexMap::from_iter([("b", 2), ("a", 10)].iter())
  // Order-independent equality
  assert_eq(m1, m2)
  assert_eq(m2.to_array(), [("b", 2), ("a", 10)])
}

///|
test "index_map_insert_full_lookup_index_and_order_ops" {
  let m : @index_map.IndexMap[String, Int32] = IndexMap([])
  // insert_full on initially empty map
  assert_eq(m.insert_full("b", 20), (0, None))
  assert_eq(m.insert_full("a", 10), (1, None))
  assert_eq(m.insert_full("c", 30), (2, None))
  // Update preserves dense index
  assert_eq(m.insert_full("a", 11), (1, Some(10)))
  assert_eq(m.set("b", 21), Some(20))
  assert_eq(m.get("a"), Some(11))
  assert_eq(m.get("missing"), None)
  assert_true(m.contains("c"))
  assert_eq(m.contains("missing"), false)
  assert_eq(m.get_index_of("c"), Some(2))
  assert_eq(m.get_index_of("missing"), None)
  assert_eq(m.get_full("a"), Some((1, "a", 11)))
  assert_eq(m.get_full("missing"), None)
  assert_eq(m.get_index(0), Some(("b", 21)))
  assert_eq(m.get_index(3), None)
  assert_eq(m.set_index(2, 31), Some(30))
  assert_eq(m.set_index(-1, 0), None)
  assert_eq(m.first(), Some(("b", 21)))
  assert_eq(m.last(), Some(("c", 31)))

  // get_or_init miss & hit
  let mut calls = 0
  assert_eq(
    m.get_or_init("d", fn() {
      calls += 1
      40
    }),
    40,
  )
  assert_eq(
    m.get_or_init("d", fn() {
      calls += 1
      99
    }),
    40,
  )
  assert_eq(calls, 1)

  // sort_keys and sort_by
  m.sort_keys()
  assert_eq(m.to_array(), [("a", 11), ("b", 21), ("c", 31), ("d", 40)])
  assert_eq(m.get_index_of("a"), Some(0))
  assert_eq(m.get_index_of("d"), Some(3))
  // Sort by value descending
  m.sort_by((_, v1, _, v2) => v2.compare(v1))
  assert_eq(m.to_array(), [("d", 40), ("c", 31), ("b", 21), ("a", 11)])
  assert_eq(m.get("d"), Some(40))
  assert_eq(m.get_index_of("d"), Some(0))

  // Single-element sort_keys / sort_by no-op
  let single = @index_map.IndexMap([("only", 1)])
  single.sort_keys()
  single.sort_by((_, _, _, _) => 0)
  assert_eq(single.to_array(), [("only", 1)])
}

///|
test "index_map_swap_vs_shift_remove_change_retain_extract_export" {
  let m = @index_map.IndexMap([
    ("k0", 0),
    ("k1", 1),
    ("k2", 2),
    ("k3", 3),
    ("k4", 4),
  ])
  // swap_remove middle moves last ("k4") to index 1
  assert_eq(m.swap_remove("k1"), Some(1))
  assert_eq(m.to_array(), [("k0", 0), ("k4", 4), ("k2", 2), ("k3", 3)])
  assert_eq(m.get_index_of("k4"), Some(1))
  assert_eq(m.swap_remove("missing"), None)
  // swap_remove on tail
  assert_eq(m.swap_remove("k3"), Some(3))
  assert_eq(m.to_array(), [("k0", 0), ("k4", 4), ("k2", 2)])
  // swap_remove_index & shift_remove_index
  assert_eq(m.swap_remove_index(0), Some(("k0", 0)))
  assert_eq(m.to_array(), [("k2", 2), ("k4", 4)])
  assert_eq(m.swap_remove_index(9), None)
  assert_eq(m.shift_remove_index(0), Some(("k2", 2)))
  assert_eq(m.to_array(), [("k4", 4)])
  assert_eq(m.shift_remove_index(-1), None)
  assert_eq(m.pop(), Some(("k4", 4)))
  assert_true(m.is_empty())

  // shift_remove triggering both incremental update and full sparse rebuild
  let big : @index_map.IndexMap[Int32, Int32] = IndexMap([])
  for i in 0..<12 {
    ignore(big.set(i, i * 10))
  }
  // Remove near front: moved = 11 => moved * 2 >= 16 -> full rebuild path
  assert_eq(big.shift_remove(0), Some(0))
  assert_eq(big.length(), 11)
  assert_eq(big.get_index(0), Some((1, 10)))
  // Remove near tail: moved = 1 => incremental sparse update path
  assert_eq(big.shift_remove(10), Some(100))
  assert_eq(big.shift_remove(999), None)
  assert_eq(big.get_index_of(11), Some(9))

  // change (4 transitions) & update
  big.change(999, _ => None)
  big.change(100, _ => Some(1000))
  big.change(100, cur => Some(cur.unwrap_or(0) + 1))
  assert_eq(big.get(100), Some(1001))
  big.change(100, _ => None)
  assert_eq(big.get(100), None)
  big.change(200, cur => Some(cur.unwrap_or(0) + 7))
  assert_eq(big.get(200), Some(7))

  // retain (keep-all no-op, then filter) & extract_if (none, then match)
  big.retain((_, _) => true)
  big.retain((k, _) => k % 2 == 0)
  for pair in big.iter() {
    assert_eq(pair.0 % 2, 0)
    assert_eq(big.get(pair.0), Some(pair.1))
  }
  let ext : Array[(Int32, Int32)] = []
  big.extract_if((_, _) => false, ext)
  assert_eq(ext, [])
  big.extract_if((k, _) => k == 2 || k == 6, ext)
  assert_true(ext.length() > 0)
  for pair in ext {
    assert_eq(big.contains(pair.0), false)
  }

  // Iterators, each, append_to, drain_into, shrink_to_fit, Eq
  let arr = big.to_array()
  assert_eq(big.iter().collect(), arr)
  assert_eq(big.iter2().iter().collect(), arr)
  assert_eq(big.keys().collect().length(), arr.length())
  assert_eq(big.values().collect().length(), arr.length())
  let mut each_sum = 0
  big.each((_, v) => each_sum += v)
  let mut iter_sum = 0
  for v in big.values() {
    iter_sum += v
  }
  assert_eq(each_sum, iter_sum)

  let other = @index_map.IndexMap::from_array(arr)
  assert_eq(big, other)
  ignore(other.set(arr[0].0, -999))
  assert_true(big != other)
  ignore(other.swap_remove(arr[0].0))
  ignore(other.set(123456, 0))
  assert_true(big != other)
  ignore(other.set(789012, 0))
  assert_true(big != other)

  // shrink_to_fit (compacts over-allocated map, then no-op when already tight, then empty)
  big.reserve(100)
  assert_true(big.capacity() >= 128)
  big.shrink_to_fit()
  assert_eq(big.capacity(), 16)
  big.shrink_to_fit()
  assert_eq(big.to_array(), arr)

  let drained : Array[(Int32, Int32)] = []
  big.drain_into(drained)
  assert_eq(drained, arr)
  assert_true(big.is_empty())
  big.shrink_to_fit()
  assert_eq(big.capacity(), 0)
}

///|
test "index_map_heavy_collisions_tombstones_and_compaction" {
  // All keys share the exact same hash, exercising multi-group V128 stride
  // (on wasm/native), linear wrap-around (on wasm-gc/js), tombstones,
  // tombstone reuse, and same-capacity tombstone compaction.
  let m : @index_map.IndexMap[CollideKey, Int32] = IndexMap([])
  for i in 0..<24 {
    assert_eq(m.set({ id: i, }, i * 10), None)
  }
  for i in 0..<24 {
    assert_eq(m.get({ id: i, }), Some(i * 10))
  }
  assert_eq(m.get({ id: 999, }), None)
  assert_eq(m.set({ id: 15, }, 155), Some(150))
  assert_eq(m.insert_full({ id: 16, }, 166).1, Some(160))

  // Remove most keys to build tombstones, then churn to hit tombstone reuse
  // and same-capacity compaction.
  for i in 0..<20 {
    assert_eq(
      m.swap_remove({ id: i, }),
      Some(if i == 15 { 155 } else if i == 16 { 166 } else { i * 10 }),
    )
  }
  for round in 0..<40 {
    let k = CollideKey::{ id: 100 + round, }
    assert_eq(m.set(k, round), None)
    assert_eq(m.get(k), Some(round))
    assert_eq(m.swap_remove(k), Some(round))
  }
  assert_eq(m.length(), 4)
  for i in 20..<24 {
    assert_eq(m.get({ id: i, }), Some(i * 10))
  }
}

///|
test "index_map_differential_fuzz_10000_steps" {
  fn ref_find(xs : Array[(Int32, Int32)], k : Int32) -> Int32 {
    for i in 0..<xs.length() {
      if xs[i].0 == k {
        return i
      }
    }
    -1
  }

  let m : @index_map.IndexMap[Int32, Int32] = IndexMap([])
  let model : Array[(Int32, Int32)] = []
  let mut rng : UInt32 = 0x517C_C1B7U
  for step in 0..<10000 {
    rng = rng * 1664525U + 1013904223U
    let op = (rng >> 24).reinterpret_as_int() % 14
    let k = ((rng >> 8).reinterpret_as_int() & 0x7FFF) % 48
    if op < 3 {
      // set
      let idx = ref_find(model, k)
      let got = m.set(k, step)
      if idx >= 0 {
        let old = model[idx].1
        model[idx] = (k, step)
        assert_eq(got, Some(old))
      } else {
        model.push((k, step))
        assert_eq(got, None)
      }
    } else if op == 3 {
      // insert_full
      let idx = ref_find(model, k)
      let (di, prev) = m.insert_full(k, step)
      if idx >= 0 {
        let old = model[idx].1
        model[idx] = (k, step)
        assert_eq(di, idx)
        assert_eq(prev, Some(old))
      } else {
        let expected_idx = model.length()
        model.push((k, step))
        assert_eq(di, expected_idx)
        assert_eq(prev, None)
      }
    } else if op < 6 {
      // get / get_index_of / get_full
      let idx = ref_find(model, k)
      if idx >= 0 {
        assert_eq(m.get(k), Some(model[idx].1))
        assert_eq(m.get_index_of(k), Some(idx))
        assert_eq(m.get_full(k), Some((idx, k, model[idx].1)))
      } else {
        assert_eq(m.get(k), None)
        assert_eq(m.get_index_of(k), None)
        assert_eq(m.get_full(k), None)
      }
    } else if op == 6 {
      // swap_remove
      let idx = ref_find(model, k)
      let got = m.swap_remove(k)
      if idx >= 0 {
        let old = model[idx].1
        let last = model.length() - 1
        if idx < last {
          model[idx] = model[last]
        }
        ignore(model.pop())
        assert_eq(got, Some(old))
      } else {
        assert_eq(got, None)
      }
    } else if op == 7 {
      // shift_remove
      let idx = ref_find(model, k)
      let got = m.shift_remove(k)
      if idx >= 0 {
        let old = model.remove(idx).1
        assert_eq(got, Some(old))
      } else {
        assert_eq(got, None)
      }
    } else if op == 8 {
      // pop
      assert_eq(m.pop(), model.pop())
    } else if op == 9 {
      // change
      let idx = ref_find(model, k)
      if step % 2 == 0 {
        m.change(k, cur => Some(cur.unwrap_or(0) + 1))
        if idx >= 0 {
          model[idx] = (k, model[idx].1 + 1)
        } else {
          model.push((k, 1))
        }
      } else {
        m.change(k, _ => None)
        if idx >= 0 {
          let last = model.length() - 1
          if idx < last {
            model[idx] = model[last]
          }
          ignore(model.pop())
        }
      }
    } else if op == 10 && model.length() > 0 {
      // set_index / get_index
      let di = step % model.length()
      assert_eq(m.get_index(di), Some(model[di]))
      let old = model[di].1
      model[di] = (model[di].0, step)
      assert_eq(m.set_index(di, step), Some(old))
    } else if op == 11 && step % 50 == 0 {
      // sort_keys
      m.sort_keys()
      model.sort_by((a, b) => a.0.compare(b.0))
    } else if op == 12 && step % 80 == 0 {
      // retain
      m.retain((key, _) => key % 3 != 0)
      let mut w = 0
      for r in 0..<model.length() {
        if model[r].0 % 3 != 0 {
          model[w] = model[r]
          w += 1
        }
      }
      while model.length() > w {
        ignore(model.pop())
      }
    } else if op == 13 && step % 200 == 0 {
      // clear + shrink_to_fit
      m.clear()
      model.clear()
      m.shrink_to_fit()
    }
    assert_eq(m.length(), model.length())
    if step % 25 == 0 {
      assert_eq(m.to_array(), model)
    }
  }
  assert_eq(m.to_array(), model)
}

///|
suberror IndexMapTestBoom {
  Boom
}

///|
priv struct UnhashedKey {
  _v : Int32
}

///|
test "IndexMap/IndexSet exception safety, re-entrant change, and unconstrained Default" {
  // Default works without Eq + Hash bounds.
  let _ = UnhashedKey::{ _v: 0, }
  let empty_unhashed : @index_map.IndexMap[UnhashedKey, Int32] = Default::default()
  assert_true(empty_unhashed.is_empty())

  // IndexMap::retain raising predicate backshifts & rebuilds sparse table cleanly.
  let m1 = @index_map.IndexMap([(1, 10), (2, 20), (3, 30), (4, 40), (5, 50)])
  let mut caught1 = false
  m1.retain((k, _) => {
    if k == 3 {
      raise IndexMapTestBoom::Boom
    }
    k % 2 == 1
  }) catch {
    Boom => caught1 = true
  }
  assert_true(caught1)
  assert_eq(m1.to_array(), [(1, 10), (3, 30), (4, 40), (5, 50)])
  assert_eq(m1.get(1), Some(10))
  assert_eq(m1.get(2), None)
  assert_eq(m1.get(5), Some(50))
  // Subsequent swap_remove_index(0) must succeed without desync/infinite loop!
  assert_eq(m1.swap_remove_index(0), Some((1, 10)))
  assert_eq(m1.to_array(), [(5, 50), (3, 30), (4, 40)])

  // IndexMap::extract_if raising predicate backshifts & rebuilds sparse table cleanly.
  let m2 = @index_map.IndexMap([(1, 10), (2, 20), (3, 30), (4, 40), (5, 50)])
  let ext2 : Array[(Int32, Int32)] = []
  let mut caught2 = false
  m2.extract_if(
    (k, _) => {
      if k == 3 {
        raise IndexMapTestBoom::Boom
      }
      k % 2 == 0
    },
    ext2,
  ) catch {
    Boom => caught2 = true
  }
  assert_true(caught2)
  assert_eq(ext2, [(2, 20)])
  assert_eq(m2.to_array(), [(1, 10), (3, 30), (4, 40), (5, 50)])
  assert_eq(m2.swap_remove_index(0), Some((1, 10)))
  assert_eq(m2.to_array(), [(5, 50), (3, 30), (4, 40)])

  // IndexSet::extract_if raising predicate backshifts & rebuilds sparse table cleanly.
  let s1 = @index_map.IndexSet([1, 2, 3, 4, 5])
  let sext : Array[Int32] = []
  let mut caught3 = false
  s1.extract_if(
    k => {
      if k == 3 {
        raise IndexMapTestBoom::Boom
      }
      k % 2 == 0
    },
    sext,
  ) catch {
    Boom => caught3 = true
  }
  assert_true(caught3)
  assert_eq(sext, [2])
  assert_eq(s1.to_array(), [1, 3, 4, 5])
  assert_eq(s1.swap_remove_index(0), Some(1))
  assert_eq(s1.to_array(), [5, 3, 4])

  // Re-entrant IndexMap::change (all 3 mutation branches).
  let cm = @index_map.IndexMap([(1, 10), (2, 20)])
  cm.change(1, prev => {
    for i in 100..<140 {
      ignore(cm.set(i, i))
    }
    Some(prev.unwrap_or(0) + 1)
  })
  assert_eq(cm.get(1), Some(11))
  cm.change(2, _ => {
    ignore(cm.set(200, 200))
    None
  })
  assert_eq(cm.get(2), None)
  cm.change(3, _ => {
    ignore(cm.set(201, 201))
    Some(30)
  })
  assert_eq(cm.get(3), Some(30))
}
