///|
fn assert_int_set_invariants(set : IntSet) -> Unit raise {
  if set.cap == 0 {
    assert_eq(set.len, 0)
    assert_eq(set.ctrl.length(), 0)
    return
  }
  assert_true(set.cap >= 16 && (set.cap & (set.cap - 1)) == 0)
  assert_eq(set.ctrl.length(), set.cap + GROUP_WIDTH)
  for i in 0..<GROUP_WIDTH {
    assert_eq(set.ctrl[set.cap + i], set.ctrl[i])
  }
  let mut full_count = 0
  let mut empty_count = 0
  for i in 0..<set.cap {
    let c = set.ctrl[i]
    if (c.to_int() & 0x80) == 0 {
      full_count += 1
      assert_eq(c, h2_tag(hash_int_set_key(set.keys_buf[i])))
    } else if c == CTRL_EMPTY {
      empty_count += 1
    } else {
      assert_eq(c, CTRL_DELETED)
    }
  }
  assert_eq(full_count, set.len)
  assert_true(empty_count >= 1)
  assert_true(set.growth_left >= 0)
}

///|
fn find_colliding_int_set_keys(count : Int32, mask : Int32) -> Array[Int32] {
  let out : Array[Int32] = Array(capacity=count)
  let mut cand = 0
  while out.length() < count {
    if h1_index(hash_int_set_key(cand), mask) == 0 {
      out.push(cand)
    }
    cand += 1
  }
  out
}

///|
test "wb: IntSet SwissTable invariants under deterministic probe collisions and tombstone churn" {
  let empty = IntSet([])
  assert_int_set_invariants(empty)

  // Generate 30 Int32 keys that all hash to bucket 0 at cap=32 (mask=31),
  // filling slots 0..27 across two 16-byte probe groups so deletions
  // deterministically create CTRL_DELETED tombstones and exercise multi-group
  // probing in find_slot, find_or_prepare_insert, and find_insert_slot.
  let keys = find_colliding_int_set_keys(30, 31)
  let tomb = IntSet([], capacity=28)
  for i in 0..<28 {
    assert_true(tomb.insert(keys[i]))
  }
  assert_eq(tomb.capacity(), 32)
  assert_eq(tomb.growth_left, 0)
  assert_int_set_invariants(tomb)
  // Verify lookup of key in second SIMD group and duplicate insert in second group.
  assert_true(tomb.contains(keys[27]))
  assert_false(tomb.insert(keys[27]))
  assert_false(tomb.contains(keys[29]))

  // Delete 20 colliding keys -> leaves tombstones with growth_left == 0.
  for i in 0..<20 {
    assert_true(tomb.remove(keys[i]))
  }
  assert_eq(tomb.growth_left, 0)
  assert_true(tomb.contains(keys[27]))
  // Next insert with len < max_load/2 triggers same-capacity tombstone rehash.
  assert_true(tomb.insert(keys[28]))
  assert_eq(tomb.capacity(), 32)
  assert_true(tomb.growth_left > 0)
  assert_int_set_invariants(tomb)
  assert_false(tomb.contains(keys[29]))

  // Cover tombstone reuse when growth_left > 0 (insert into CTRL_DELETED slot).
  let reuse = IntSet([], capacity=28)
  for i in 0..<20 {
    assert_true(reuse.insert(keys[i]))
  }
  assert_true(reuse.growth_left > 0)
  assert_true(reuse.remove(keys[5]))
  let gl_before = reuse.growth_left
  assert_true(reuse.insert(keys[25]))
  assert_true(reuse.contains(keys[25]))
  assert_true(reuse.growth_left <= gl_before)
  assert_int_set_invariants(reuse)

  // Cover reserve() same-capacity tombstone compaction path.
  let tomb2 = IntSet([], capacity=28)
  for i in 0..<28 {
    ignore(tomb2.insert(keys[i]))
  }
  for i in 0..<20 {
    ignore(tomb2.remove(keys[i]))
  }
  assert_eq(tomb2.growth_left, 0)
  tomb2.reserve(10)
  assert_eq(tomb2.capacity(), 32)
  assert_true(tomb2.growth_left > 0)
  assert_int_set_invariants(tomb2)

  // Cover find_insert_slot multi-group scan via rehash of 28 colliding keys.
  let big_collide = IntSet([], capacity=28)
  for i in 0..<28 {
    ignore(big_collide.insert(keys[i]))
  }
  big_collide.rehash(32)
  assert_int_set_invariants(big_collide)
  for i in 0..<28 {
    assert_true(big_collide.contains(keys[i]))
  }
}

///|
test "wb: IntSet same-H2 different-key collision exercises tag mismatch continuation" {
  // Find two distinct keys with identical (h1, h2) at cap=16 (mask=15).
  let mask = 15
  let k0 = 0
  let h0 = hash_int_set_key(k0)
  let target_h1 = h1_index(h0, mask)
  let target_h2 = h2_tag(h0)
  let mut k1 = 1
  while h1_index(hash_int_set_key(k1), mask) != target_h1 ||
        h2_tag(hash_int_set_key(k1)) != target_h2 {
    k1 += 1
  }
  let mut k2 = k1 + 1
  while h1_index(hash_int_set_key(k2), mask) != target_h1 ||
        h2_tag(hash_int_set_key(k2)) != target_h2 {
    k2 += 1
  }
  let s = IntSet([], capacity=14)
  assert_true(s.insert(k0))
  assert_true(s.insert(k1))
  assert_true(s.contains(k0))
  assert_true(s.contains(k1))
  assert_false(s.contains(k2))
  assert_false(s.insert(k1))
  assert_true(s.remove(k0))
  assert_false(s.contains(k0))
  assert_true(s.contains(k1))
  assert_int_set_invariants(s)
}
