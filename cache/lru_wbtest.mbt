///|
#derive(Eq, Debug)
priv struct ExactHashKey {
  id : Int32
  h : Int32
}

///|
impl Hash for ExactHashKey with fn hash_combine(self, hasher) {
  hasher.combine_int(self.id)
}

///|
impl Hash for ExactHashKey with fn hash(self) {
  self.h
}

///|
test "cache_common_lru_sizing_and_probe_dist" {
  assert_eq(clamp_cache_cap(-5), 0)
  assert_eq(clamp_cache_cap(0), 0)
  assert_eq(clamp_cache_cap(10), 10)
  assert_eq(clamp_cache_cap(CACHE_MAX_CAP), CACHE_MAX_CAP)
  assert_eq(clamp_cache_cap(CACHE_MAX_CAP + 1), CACHE_MAX_CAP)

  assert_eq(cache_index_cap(0), 0)
  assert_eq(cache_index_cap(1), 16)
  assert_eq(cache_index_cap(8), 16)
  assert_eq(cache_index_cap(9), 32)
  assert_eq(cache_index_cap(256), 512)
  assert_eq(cache_index_cap(CACHE_MAX_CAP), CACHE_MAX_BUCKETS)
  assert_eq(cache_index_cap(CACHE_MAX_CAP + 1), CACHE_MAX_BUCKETS)

  // Both non-wrapping (`slot >= home`) and wrapping (`slot < home`) distances
  assert_eq(cache_probe_dist(5, 3, 16), 2)
  assert_eq(cache_probe_dist(3, 3, 16), 0)
  assert_eq(cache_probe_dist(1, 14, 16), 3)
}

///|
test "lru_cache_backward_shift_wraparound_and_non_shift_branch" {
  // Capacity 6 => index_cap 16 (mask 15).
  // Place k0 at home 14, k1 at home 14 (-> bucket 15), k2 at home 15 (-> bucket 0),
  // k3 at home 1 (-> bucket 1). Removing k0 (bucket 14):
  // - k1 (home 14, cur 15) shifts to 14 (hole = 15)
  // - k2 (home 15, cur 0, wrapped!) shifts to 15 (hole = 0)
  // - k3 (home 1, cur 1) has dist_cur = 0, dist_hole = 15 -> does NOT shift!
  let lru : LruCache[ExactHashKey, Int32] = LruCache(6)
  let k0 = ExactHashKey::{ id: 0, h: 14, }
  let k1 = ExactHashKey::{ id: 1, h: 14, }
  let k2 = ExactHashKey::{ id: 2, h: 15, }
  let k3 = ExactHashKey::{ id: 3, h: 1, }
  ignore(lru.set(k0, 100))
  ignore(lru.set(k1, 101))
  ignore(lru.set(k2, 102))
  ignore(lru.set(k3, 103))
  assert_eq(lru.remove(k0), Some(100))
  assert_eq(lru.peek(k0), None)
  assert_eq(lru.peek(k1), Some(101))
  assert_eq(lru.peek(k2), Some(102))
  assert_eq(lru.peek(k3), Some(103))
  // Also test find_bucket_by_slot when slot is displaced from its home bucket
  // (evict k1 which was shifted, then k2 which wrapped).
  assert_eq(lru.pop_lru(), Some((k1, 101)))
  assert_eq(lru.pop_lru(), Some((k2, 102)))
  assert_eq(lru.pop_lru(), Some((k3, 103)))
  assert_true(lru.is_empty())
}

///|
test "lru_cache_split_int32_stat_carry_rollover" {
  let lru : LruCache[Int32, Int32] = LruCache(1)
  ignore(lru.set(1, 10))
  // Force hit_lo, miss_lo, evict_lo right at the STAT_CARRY - 1 boundary.
  lru.hit_lo = STAT_CARRY - 1
  lru.miss_lo = STAT_CARRY - 1
  lru.evict_lo = STAT_CARRY - 1
  assert_eq(lru.get(1), Some(10))
  assert_eq(lru.get(2), None)
  assert_eq(lru.set_evicting(2, 20), Some((1, 10)))
  assert_eq(lru.hit_lo, 0)
  assert_eq(lru.hit_hi, 1)
  assert_eq(lru.miss_lo, 0)
  assert_eq(lru.miss_hi, 1)
  assert_eq(lru.evict_lo, 0)
  assert_eq(lru.evict_hi, 1)
  let st = lru.stats()
  assert_eq(st.hits(), STAT_CARRY.to_int64())
  assert_eq(st.misses(), STAT_CARRY.to_int64())
  assert_eq(st.evictions(), STAT_CARRY.to_int64())
}
