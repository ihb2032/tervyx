///|
fn next_rng(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
test "Key null sentinel and #valtype traits" {
  let null_key : @slot_map.Key = Default::default()
  assert_true(null_key.is_null())
  assert_eq(null_key, @slot_map.Key::null())
  assert_eq(null_key.index(), 0)
  assert_eq(null_key.version(), 0U)
  let sm : @slot_map.SlotMap[Int32] = SlotMap(capacity=-4)
  assert_false(sm.contains(null_key))
  assert_eq(sm.get(null_key), None)
  assert_false(sm.set(null_key, 1))
  assert_eq(sm.remove(null_key), None)
  let k1 = sm.insert(10)
  let k2 = sm.insert(20)
  assert_false(k1.is_null())
  assert_eq(k1.index(), 0)
  assert_eq(k1.version(), 1U)
  assert_true(k1 < k2)
  assert_not_eq(k1, k2)
  let m : Map[@slot_map.Key, Int32] = Map([])
  m[k1] = 100
  assert_eq(m.get(k1), Some(100))
  debug_inspect(k1, content="{ idx: 0, ver: 1 }")
}

///|
test "SlotMap ABA protection, traits, insert_with_key, retain, drain, and 5000-step differential" {
  let def : @slot_map.SlotMap[Int32] = Default::default()
  assert_true(def.is_empty())
  debug_inspect(def, content="<SlotMap: {}>")

  let sm : @slot_map.SlotMap[Int32] = SlotMap(capacity=4)
  let self_key = sm.insert_with_key(k => k.index() * 10 + 7)
  assert_eq(sm.get(self_key), Some(7))
  assert_true(sm.update(self_key, v => v + 1))
  assert_eq(sm.get(self_key), Some(8))
  assert_false(sm.update(@slot_map.Key::null(), v => v + 1))
  debug_inspect(sm, content="<SlotMap: { { idx: 0, ver: 1 }: 8 }>")
  assert_eq(sm.remove(self_key), Some(8))
  // Re-insert reuses slot 0 with bumped version; old key must NOT match!
  let reused = sm.insert(99)
  assert_eq(reused.index(), 0)
  assert_eq(reused.version(), 3U)
  assert_eq(sm.get(self_key), None)
  assert_false(sm.set(self_key, 1))
  assert_false(sm.update(self_key, v => v + 1))
  assert_eq(sm.remove(self_key), None)
  assert_eq(sm.get(reused), Some(99))

  let k2 = sm.insert(200)
  let k3 = sm.insert(300)
  let k4 = sm.insert(400)
  sm.retain((_, v) => v >= 200)
  assert_eq(sm.length(), 3)
  assert_false(sm.contains(reused))
  assert_true(sm.contains(k2))
  assert_true(sm.contains(k3))
  let ext : Array[(@slot_map.Key, Int32)] = []
  sm.extract_if((_, v) => v == 400, ext)
  assert_eq(ext, [(k4, 400)])
  let snap : Array[(@slot_map.Key, Int32)] = []
  sm.append_to(snap)
  assert_eq(snap.length(), 2)
  assert_eq(sm.to_array(), snap)
  let visited : Array[(@slot_map.Key, Int32)] = []
  sm.each((k, v) => visited.push((k, v)))
  assert_eq(visited, snap)
  let drained : Array[(@slot_map.Key, Int32)] = []
  sm.drain_into(drained)
  assert_eq(drained.length(), 2)
  assert_true(sm.is_empty())
  assert_eq(sm.get(k2), None)

  // Randomized 5000-step differential test vs Map[Key, Int32] + stale key bank.
  let rng = Ref(0x13579BDF2468ACE0UL)
  let map : @slot_map.SlotMap[Int32] = SlotMap()
  let ref_map : Map[@slot_map.Key, Int32] = Map([])
  let live_keys : Array[@slot_map.Key] = []
  let stale_keys : Array[@slot_map.Key] = []
  for step in 0..<5000 {
    let op = (next_rng(rng) % 7UL).to_int()
    match op {
      0 | 1 | 2 => {
        let k = map.insert(step)
        assert_false(ref_map.contains(k))
        ref_map[k] = step
        live_keys.push(k)
      }
      3 =>
        if live_keys.length() > 0 {
          let i = (next_rng(rng) % live_keys.length().to_uint64()).to_int()
          let k = live_keys.remove(i)
          assert_eq(map.remove(k), ref_map.get(k))
          ref_map.remove(k)
          stale_keys.push(k)
        }
      4 =>
        if live_keys.length() > 0 {
          let i = (next_rng(rng) % live_keys.length().to_uint64()).to_int()
          let k = live_keys[i]
          assert_true(map.set(k, step * 2))
          ref_map[k] = step * 2
        }
      5 =>
        if stale_keys.length() > 0 {
          let i = (next_rng(rng) % stale_keys.length().to_uint64()).to_int()
          let stale = stale_keys[i]
          assert_false(map.contains(stale))
          assert_eq(map.get(stale), None)
          assert_false(map.set(stale, -1))
          assert_eq(map.remove(stale), None)
        }
      _ =>
        if map.length() > 80 {
          for k in live_keys {
            stale_keys.push(k)
          }
          live_keys.clear()
          map.clear()
          ref_map.clear()
        }
    }
    assert_eq(map.length(), ref_map.length())
    assert_eq(map.is_empty(), ref_map.is_empty())
    if step % 250 == 0 {
      let mut seen = 0
      for k, v in map.iter2() {
        assert_eq(ref_map.get(k), Some(v))
        seen += 1
      }
      assert_eq(seen, ref_map.length())
      assert_eq(map.iter().count(), ref_map.length())
      assert_eq(map.keys().count(), ref_map.length())
      assert_eq(map.values().count(), ref_map.length())
    }
  }
}

///|
test "DenseSlotMap 5000-step differential test, traits, and dense packing" {
  let def : @slot_map.DenseSlotMap[Int32] = Default::default()
  assert_true(def.is_empty())
  debug_inspect(def, content="<DenseSlotMap: {}>")

  let empty : @slot_map.DenseSlotMap[Int32] = DenseSlotMap(capacity=-2)
  let null_key = @slot_map.Key::null()
  assert_false(empty.contains(null_key))
  assert_eq(empty.get(null_key), None)
  assert_false(empty.set(null_key, 1))
  assert_false(empty.update(null_key, v => v + 1))
  assert_eq(empty.remove(null_key), None)
  let dk = empty.insert(42)
  let dk2 = empty.insert(10)
  let dk3 = empty.insert(50)
  assert_true(empty.update(dk, v => v + 1))
  assert_eq(empty.get(dk), Some(43))
  empty.retain((_, v) => v >= 20)
  assert_false(empty.contains(dk2))
  assert_false(empty.update(dk2, v => v + 1))
  let dext : Array[(@slot_map.Key, Int32)] = []
  empty.extract_if((_, v) => v == 50, dext)
  assert_eq(dext, [(dk3, 50)])
  let dsnap : Array[(@slot_map.Key, Int32)] = []
  empty.append_to(dsnap)
  assert_eq(dsnap, [(dk, 43)])
  assert_eq(empty.to_array(), [(dk, 43)])
  let dvisited : Array[(@slot_map.Key, Int32)] = []
  empty.each((k, v) => dvisited.push((k, v)))
  assert_eq(dvisited, [(dk, 43)])
  debug_inspect(empty, content="<DenseSlotMap: { { idx: 0, ver: 1 }: 43 }>")
  let ddrain : Array[(@slot_map.Key, Int32)] = []
  empty.drain_into(ddrain)
  assert_eq(ddrain, [(dk, 43)])
  assert_true(empty.is_empty())

  let rng = Ref(0x2468ACE013579BDFUL)
  let dsm : @slot_map.DenseSlotMap[Int32] = DenseSlotMap()
  let ref_map : Map[@slot_map.Key, Int32] = Map([])
  let live_keys : Array[@slot_map.Key] = []
  let stale_keys : Array[@slot_map.Key] = []
  for step in 0..<5000 {
    let op = (next_rng(rng) % 7UL).to_int()
    match op {
      0 | 1 | 2 => {
        let k = dsm.insert(step)
        ref_map[k] = step
        live_keys.push(k)
      }
      3 =>
        if live_keys.length() > 0 {
          let i = (next_rng(rng) % live_keys.length().to_uint64()).to_int()
          let k = live_keys.remove(i)
          assert_eq(dsm.remove(k), ref_map.get(k))
          ref_map.remove(k)
          stale_keys.push(k)
        }
      4 =>
        if live_keys.length() > 0 {
          let i = (next_rng(rng) % live_keys.length().to_uint64()).to_int()
          let k = live_keys[i]
          assert_true(dsm.set(k, step + 1))
          ref_map[k] = step + 1
        }
      5 =>
        if stale_keys.length() > 0 {
          let i = (next_rng(rng) % stale_keys.length().to_uint64()).to_int()
          let stale = stale_keys[i]
          assert_false(dsm.contains(stale))
          assert_eq(dsm.get(stale), None)
          assert_false(dsm.set(stale, 0))
          assert_eq(dsm.remove(stale), None)
        }
      _ =>
        if dsm.length() > 80 {
          for k in live_keys {
            stale_keys.push(k)
          }
          live_keys.clear()
          dsm.clear()
          ref_map.clear()
        }
    }
    assert_eq(dsm.length(), ref_map.length())
    assert_eq(dsm.is_empty(), ref_map.is_empty())
    if step % 250 == 0 {
      let mut count = 0
      for k, v in dsm.iter2() {
        assert_eq(ref_map.get(k), Some(v))
        assert_eq(dsm.get(k), Some(v))
        assert_true(dsm.contains(k))
        count += 1
      }
      assert_eq(count, ref_map.length())
      assert_eq(dsm.iter().count(), ref_map.length())
      assert_eq(dsm.keys().count(), ref_map.length())
      assert_eq(dsm.values().count(), ref_map.length())
    }
  }
}

///|
test "SecondaryMap version safety, traits, and differential test" {
  let def : @slot_map.SecondaryMap[Int32] = Default::default()
  assert_true(def.is_empty())
  debug_inspect(def, content="<SecondaryMap: {}>")

  let primary : @slot_map.SlotMap[String] = SlotMap()
  let sec : @slot_map.SecondaryMap[Int32] = SecondaryMap(capacity=-1)
  let null_key = @slot_map.Key::null()
  assert_eq(sec.set(null_key, 1), None)
  assert_false(sec.contains(null_key))
  assert_eq(sec.get(null_key), None)
  assert_false(sec.update(null_key, v => v + 1))
  assert_eq(sec.remove(null_key), None)

  let k1 = primary.insert("a")
  let k2 = primary.insert("b")
  let k3 = primary.insert("c")
  assert_eq(sec.set(k1, 10), None)
  assert_eq(sec.set(k1, 11), Some(10))
  assert_true(sec.update(k1, v => v + 1))
  assert_eq(sec.get(k1), Some(12))
  debug_inspect(sec, content="<SecondaryMap: { { idx: 0, ver: 1 }: 12 }>")
  assert_eq(sec.set(k2, 20), None)
  assert_eq(sec.set(k3, 30), None)
  assert_eq(sec.length(), 3)
  assert_true(sec.contains(k1))
  assert_eq(sec.keys().count(), 3)
  assert_eq(sec.values().count(), 3)
  sec.retain((_, v) => v != 30)
  assert_false(sec.contains(k3))
  assert_false(sec.update(k3, v => v + 1))

  // Remove k1 from primary and reuse its slot -> new key overwrites secondary slot cleanly.
  ignore(primary.remove(k1))
  let k1_new = primary.insert("a2")
  assert_eq(k1_new.index(), k1.index())
  assert_eq(sec.get(k1_new), None)
  assert_eq(sec.remove(k1_new), None)
  assert_eq(sec.set(k1_new, 99), None)
  assert_eq(sec.length(), 2)
  assert_eq(sec.get(k1), None)
  assert_eq(sec.get(k1_new), Some(99))

  let mut sum = 0
  for _, v in sec.iter2() {
    sum += v
  }
  assert_eq(sum, 119)
  assert_eq(sec.iter().count(), 2)
  let ssnap : Array[(@slot_map.Key, Int32)] = []
  sec.append_to(ssnap)
  assert_eq(ssnap.length(), 2)
  assert_eq(sec.to_array(), ssnap)
  let svisited : Array[(@slot_map.Key, Int32)] = []
  sec.each((k, v) => svisited.push((k, v)))
  assert_eq(svisited, ssnap)
  let sext : Array[(@slot_map.Key, Int32)] = []
  sec.extract_if((_, v) => v == 20, sext)
  assert_eq(sext, [(k2, 20)])

  // Sparse high-index jump triggers multi-doubling buffer growth in SecondaryMap.
  let mut far_key = k1_new
  for i in 0..<25 {
    far_key = primary.insert("extra-\{i}")
  }
  assert_eq(sec.set(far_key, 777), None)
  assert_eq(sec.get(far_key), Some(777))
  assert_eq(sec.remove(far_key), Some(777))
  assert_eq(sec.length(), 1)
  let sdrain : Array[(@slot_map.Key, Int32)] = []
  sec.drain_into(sdrain)
  assert_eq(sdrain, [(k1_new, 99)])
  assert_true(sec.is_empty())
  ignore(sec.set(k1_new, 1))
  assert_eq(sec.remove(k1_new), Some(1))
  ignore(sec.set(k1_new, 2))
  sec.clear()
  assert_true(sec.is_empty())
  assert_eq(sec.get(k1_new), None)
}

///|
suberror TestBoom

///|
test "SlotMap::insert_with_key rolls back slot on callback error" {
  let sm : @slot_map.SlotMap[String] = SlotMap()
  let k0 = sm.insert("ok")
  let leaked : Ref[@slot_map.Key] = Ref(@slot_map.Key::null())
  try
    ignore(
      sm.insert_with_key(k => {
        leaked.val = k
        raise TestBoom
      }),
    )
  catch {
    TestBoom => ()
  } noraise {
    _ => fail("expected TestBoom")
  }
  assert_eq(sm.length(), 1)
  assert_false(sm.contains(leaked.val))
  assert_eq(sm.get(leaked.val), None)
  assert_eq(sm.values().collect(), ["ok"])
  let k1 = sm.insert("reused")
  assert_eq(k1.index(), leaked.val.index())
  assert_not_eq(k1, leaked.val)
  assert_eq(sm.length(), 2)
  assert_eq(sm.get(k0), Some("ok"))
  assert_eq(sm.get(k1), Some("reused"))
  assert_eq(sm.get(leaked.val), None)
}

///|
test "SecondaryMap::set rejects stale key without overwriting newer occupant" {
  let primary : @slot_map.SlotMap[String] = SlotMap()
  let sec : @slot_map.SecondaryMap[String] = SecondaryMap()
  let old_k = primary.insert("old")
  ignore(primary.remove(old_k))
  let new_k = primary.insert("new")
  assert_eq(old_k.index(), new_k.index())
  assert_eq(sec.set(new_k, "fresh-data"), None)
  assert_eq(sec.set(old_k, "stale-overwrite"), None)
  assert_eq(sec.length(), 1)
  assert_eq(sec.get(new_k), Some("fresh-data"))
  assert_eq(sec.get(old_k), None)
}
