///|
fn[V] assert_int_map_invariants(map : IntMap[V]) -> Unit raise {
  if map.cap == 0 {
    assert_eq(map.len, 0)
    assert_eq(map.ctrl.length(), 0)
    return
  }
  assert_true(map.cap >= 16 && (map.cap & (map.cap - 1)) == 0)
  assert_eq(map.ctrl.length(), map.cap + GROUP_WIDTH)
  for i in 0..<GROUP_WIDTH {
    assert_eq(map.ctrl[map.cap + i], map.ctrl[i])
  }
  let mut full_count = 0
  let mut empty_count = 0
  for i in 0..<map.cap {
    let c = map.ctrl[i]
    if (c.to_int() & 0x80) == 0 {
      full_count += 1
      assert_eq(c, h2_tag(hash_int32(map.keys_buf[i])))
      assert_true(map.vals_buf[i] is Some(_))
    } else {
      if c == CTRL_EMPTY {
        empty_count += 1
      } else {
        assert_eq(c, CTRL_DELETED)
      }
      assert_true(map.vals_buf[i] is None)
    }
  }
  assert_eq(full_count, map.len)
  assert_true(empty_count >= 1)
  assert_true(map.growth_left >= 0)
}

///|
fn find_colliding_int_keys(count : Int32, mask : Int32) -> Array[Int32] {
  let out : Array[Int32] = Array(capacity=count)
  let mut cand = 0
  while out.length() < count {
    if h1_index(hash_int32(cand), mask) == 0 {
      out.push(cand)
    }
    cand += 1
  }
  out
}

///|
test "wb: IntMap SwissTable invariants under deterministic probe collisions and tombstone churn" {
  let empty : IntMap[Int32] = IntMap([])
  assert_int_map_invariants(empty)

  // Generate 30 Int32 keys that all hash to bucket 0 at cap=32 (mask=31),
  // filling slots 0..27 contiguously so deletions deterministically create
  // CTRL_DELETED tombstones across all four backends.
  let keys = find_colliding_int_keys(30, 31)
  let tomb : IntMap[Int32] = IntMap([], capacity=28)
  for i in 0..<28 {
    assert_eq(tomb.set(keys[i], i), None)
  }
  assert_eq(tomb.capacity(), 32)
  assert_eq(tomb.growth_left, 0)
  assert_int_map_invariants(tomb)
  for i in 0..<20 {
    assert_eq(tomb.remove(keys[i]), Some(i))
  }
  assert_eq(tomb.growth_left, 0)
  // Next insert with len < max_load/2 must trigger same-capacity tombstone rehash.
  assert_eq(tomb.set(keys[28], 28), None)
  assert_eq(tomb.capacity(), 32)
  assert_true(tomb.growth_left > 0)
  assert_int_map_invariants(tomb)
  assert_eq(tomb.get(keys[29]), None)

  // Also cover reserve() same-capacity tombstone compaction path.
  let tomb2 : IntMap[Int32] = IntMap([], capacity=28)
  for i in 0..<28 {
    ignore(tomb2.set(keys[i], i))
  }
  for i in 0..<20 {
    ignore(tomb2.remove(keys[i]))
  }
  assert_eq(tomb2.growth_left, 0)
  tomb2.reserve(10)
  assert_eq(tomb2.capacity(), 32)
  assert_true(tomb2.growth_left > 0)
  assert_int_map_invariants(tomb2)
}
