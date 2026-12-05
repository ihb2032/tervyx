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
  let sm : @slot_map.SlotMap[Int32] = @slot_map.SlotMap(capacity=-4)
  assert_false(sm.contains_key(null_key))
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

  let sm : @slot_map.SlotMap[Int32] = @slot_map.SlotMap(capacity=4)
  let self_key = sm.insert_with_key(k => k.index() * 10 + 7)
  assert_eq(sm.get(self_key), Some(7))
  assert_eq(sm.slot_count(), 1)
  debug_inspect(sm, content="<SlotMap: { { idx: 0, ver: 1 }: 7 }>")
  assert_eq(sm.remove(self_key), Some(7))
  // Re-insert reuses slot 0 with bumped version; old key must NOT match!
  let reused = sm.insert(99)
  assert_eq(reused.index(), 0)
  assert_eq(reused.version(), 3U)
  assert_eq(sm.get(self_key), None)
  assert_false(sm.set(self_key, 1))
  assert_eq(sm.remove(self_key), None)
  assert_eq(sm.get(reused), Some(99))

  let k2 = sm.insert(200)
  let k3 = sm.insert(300)
  sm.retain((_, v) => v >= 200)
  assert_eq(sm.length(), 2)
  assert_false(sm.contains_key(reused))
  assert_true(sm.contains_key(k2))
  assert_true(sm.contains_key(k3))
  let drained = sm.drain()
  assert_eq(drained.length(), 2)
  assert_true(sm.is_empty())
  assert_eq(sm.get(k2), None)

  // Randomized 5000-step differential test vs Map[Key, Int32] + stale key bank.
  let rng = Ref(0x13579BDF2468ACE0UL)
  let map : @slot_map.SlotMap[Int32] = @slot_map.SlotMap()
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
          assert_false(map.contains_key(stale))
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

  let empty : @slot_map.DenseSlotMap[Int32] = @slot_map.DenseSlotMap(
    capacity=-2,
  )
  let null_key = @slot_map.Key::null()
  assert_false(empty.contains_key(null_key))
  assert_eq(empty.get(null_key), None)
  assert_false(empty.set(null_key, 1))
  assert_eq(empty.remove(null_key), None)
  let dk = empty.insert(42)
  debug_inspect(empty, content="<DenseSlotMap: { { idx: 0, ver: 1 }: 42 }>")
  ignore(empty.remove(dk))

  let rng = Ref(0x2468ACE013579BDFUL)
  let dsm : @slot_map.DenseSlotMap[Int32] = @slot_map.DenseSlotMap()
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
          assert_false(dsm.contains_key(stale))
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
        assert_true(dsm.contains_key(k))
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

  let primary : @slot_map.SlotMap[String] = @slot_map.SlotMap()
  let sec : @slot_map.SecondaryMap[Int32] = @slot_map.SecondaryMap(capacity=-1)
  let null_key = @slot_map.Key::null()
  assert_eq(sec.insert(null_key, 1), None)
  assert_false(sec.contains_key(null_key))
  assert_eq(sec.get(null_key), None)
  assert_eq(sec.remove(null_key), None)

  let k1 = primary.insert("a")
  let k2 = primary.insert("b")
  assert_eq(sec.insert(k1, 10), None)
  assert_eq(sec.insert(k1, 11), Some(10))
  debug_inspect(sec, content="<SecondaryMap: { { idx: 0, ver: 1 }: 11 }>")
  assert_eq(sec.insert(k2, 20), None)
  assert_eq(sec.length(), 2)
  assert_true(sec.contains_key(k1))
  assert_eq(sec.get(k1), Some(11))

  // Remove k1 from primary and reuse its slot -> new key overwrites secondary slot cleanly.
  ignore(primary.remove(k1))
  let k1_new = primary.insert("a2")
  assert_eq(k1_new.index(), k1.index())
  assert_eq(sec.get(k1_new), None)
  assert_eq(sec.remove(k1_new), None)
  assert_eq(sec.insert(k1_new, 99), None)
  assert_eq(sec.length(), 2)
  assert_eq(sec.get(k1), None)
  assert_eq(sec.get(k1_new), Some(99))

  let mut sum = 0
  for _, v in sec.iter2() {
    sum += v
  }
  assert_eq(sum, 119)
  assert_eq(sec.iter().count(), 2)
  assert_eq(sec.remove(k2), Some(20))
  assert_eq(sec.length(), 1)
  sec.clear()
  assert_true(sec.is_empty())
  assert_eq(sec.get(k1_new), None)
}
