///|
fn[K : Hash, V] assert_swiss_invariants(map : FlatHashMap[K, V]) -> Unit raise {
  if map.cap == 0 {
    assert_eq(map.len, 0)
    assert_eq(map.ctrl.length(), 0)
    return
  }
  assert_true(map.cap >= 16 && (map.cap & (map.cap - 1)) == 0)
  assert_eq(map.ctrl.length(), map.cap + GROUP_WIDTH)
  // Mirrored tail invariant: ctrl[cap + i] == ctrl[i] for i in 0..15.
  for i in 0..<GROUP_WIDTH {
    assert_eq(map.ctrl[map.cap + i], map.ctrl[i])
  }
  let mut full_count = 0
  let mut empty_count = 0
  for i in 0..<map.cap {
    let c = map.ctrl[i]
    if (c.to_int() & 0x80) == 0 {
      full_count += 1
      assert_eq(c, h2_tag(hash_key(map.keys_buf[i])))
    } else if c == CTRL_EMPTY {
      empty_count += 1
    } else {
      assert_eq(c, CTRL_DELETED)
    }
  }
  assert_eq(full_count, map.len)
  assert_true(empty_count >= 1)
  assert_true(map.growth_left >= 0)
}

///|
#derive(Eq)
struct CollideKey {
  id : Int32
}

///|
impl Hash for CollideKey with fn hash_combine(_self, hasher) {
  // Deliberately constant hash to force 100% probe collisions & tombstone chains.
  hasher.combine_int(0)
}

///|
test "wb: SwissTable invariants under 100% hash collision and tombstone churn" {
  let map : FlatHashMap[CollideKey, Int32] = FlatHashMap([])
  assert_swiss_invariants(map)
  // Insert 40 colliding keys (forces multiple resizes across cap=16, 32, 64).
  for i in 0..<40 {
    assert_eq(map.set({ id: i, }, i * 10), None)
    assert_swiss_invariants(map)
  }
  for i in 0..<40 {
    assert_eq(map.get({ id: i, }), Some(i * 10))
  }
  assert_eq(map.get({ id: 999, }), None)
  // Delete 35 keys to create tombstones, then churn inserts to force same-cap tombstone rehash.
  for i in 0..<35 {
    assert_eq(map.remove({ id: i, }), Some(i * 10))
    assert_swiss_invariants(map)
  }
  let cap_before = map.capacity()
  for round in 0..<120 {
    let k = CollideKey::{ id: 1000 + round, }
    assert_eq(map.set(k, round), None)
    assert_eq(map.remove(k), Some(round))
  }
  assert_swiss_invariants(map)
  // Same-capacity tombstone rehash must prevent unbounded capacity growth.
  assert_eq(map.capacity(), cap_before)
  for i in 35..<40 {
    assert_eq(map.get({ id: i, }), Some(i * 10))
  }
  // Force genuine DELETED tombstones with CollideKey at cap=32 (28 contiguous
  // full slots, 4 EMPTY slots): deleting 0..20 writes CTRL_DELETED and keeps
  // growth_left == 0 with len == 8 < 14, so the next set triggers rehash(cap).
  let tomb : FlatHashMap[CollideKey, Int32] = FlatHashMap([], capacity=28)
  for i in 0..<28 {
    assert_eq(tomb.set({ id: i, }, i), None)
  }
  assert_eq(tomb.capacity(), 32)
  assert_eq(tomb.growth_left, 0)
  for i in 0..<20 {
    assert_eq(tomb.remove({ id: i, }), Some(i))
  }
  assert_eq(tomb.growth_left, 0)
  assert_eq(tomb.set({ id: 999, }, 999), None)
  assert_eq(tomb.capacity(), 32)
  assert_true(tomb.growth_left > 0)
  assert_swiss_invariants(tomb)
  // Saturate tombstones deterministically (independent of random Hasher seed)
  // and call reserve() with required <= max_load but > len + growth_left.
  let tomb2 : FlatHashMap[CollideKey, Int32] = FlatHashMap([], capacity=28)
  for i in 0..<28 {
    ignore(tomb2.set({ id: i, }, i))
  }
  for i in 0..<20 {
    ignore(tomb2.remove({ id: i, }))
  }
  assert_eq(tomb2.growth_left, 0)
  tomb2.reserve(10)
  assert_eq(tomb2.capacity(), 32)
  assert_true(tomb2.growth_left > 0)
  assert_swiss_invariants(tomb2)
}

///|
test "wb: overflow-safe sizing and growth helpers" {
  assert_eq(next_pow2_cap(-5), 0)
  assert_eq(next_pow2_cap(0), 0)
  assert_eq(next_pow2_cap(1), 16)
  assert_eq(next_pow2_cap(14), 16)
  assert_eq(next_pow2_cap(15), 32)
  assert_eq(next_pow2_cap(SWISS_MAX_ENTRIES), SWISS_MAX_CAP)
  assert_eq(next_pow2_cap(SWISS_MAX_ENTRIES + 1), SWISS_MAX_CAP)
  assert_eq(next_pow2_cap(2147483647), SWISS_MAX_CAP)
  assert_eq(swiss_reserve_target(10, -5), 10)
  assert_eq(swiss_reserve_target(10, 0), 10)
  assert_eq(swiss_reserve_target(10, 20), 30)
  assert_eq(swiss_reserve_target(10, 2147483647), SWISS_MAX_ENTRIES)
  assert_eq(swiss_next_growth_cap(32, 4), 32)
  assert_eq(swiss_next_growth_cap(32, 20), 64)
  assert_eq(
    swiss_next_growth_cap(SWISS_MAX_CAP, SWISS_MAX_ENTRIES),
    SWISS_MAX_CAP,
  )
  assert_eq(sorted_grow_cap(8), 16)
  assert_eq(sorted_grow_cap(536870912), SORTED_MAX_CAP)
}
