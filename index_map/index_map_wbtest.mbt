///|
#derive(Eq)
priv struct WbExactKey {
  id : Int32
  h : Int32
}

///|
impl Hash for WbExactKey with fn hash_combine(self, hasher) {
  hasher.combine_int(self.id)
}

///|
impl Hash for WbExactKey with fn hash(self) {
  self.h
}

///|
fn[K, V] assert_index_map_invariants(m : IndexMap[K, V]) -> Unit raise {
  assert_true(m.len >= 0 && m.len <= m.entry_cap)
  if m.bucket_cap == 0 {
    assert_eq(m.len, 0)
    assert_eq(m.mask, 0)
    assert_eq(m.growth_left, 0)
    return
  }
  assert_true(m.bucket_cap >= 16)
  assert_eq(m.mask, m.bucket_cap - 1)
  let mut full_count = 0
  let mut empty_count = 0
  for b in 0..<m.bucket_cap {
    let c = m.ctrl.unsafe_get(b)
    if c == CTRL_EMPTY {
      empty_count += 1
    } else if c != CTRL_DELETED {
      full_count += 1
      let di = m.indices.unsafe_get(b)
      assert_true(di >= 0 && di < m.len)
      assert_eq(c, h2_tag(m.hashes_buf.unsafe_get(di)))
    }
  }
  assert_eq(full_count, m.len)
  assert_true(empty_count >= 1)
  for di in 0..<m.len {
    let b = m.find_bucket_by_dense_idx(di, m.hashes_buf.unsafe_get(di))
    assert_true(b >= 0 && b < m.bucket_cap)
    assert_eq(m.indices.unsafe_get(b), di)
  }
}

///|
test "index_common_helpers_and_bounds" {
  assert_eq(index_max_load(16), 14)
  assert_eq(index_max_load(32), 28)

  assert_eq(index_next_pow2_cap(-1), 0)
  assert_eq(index_next_pow2_cap(0), 0)
  assert_eq(index_next_pow2_cap(1), 16)
  assert_eq(index_next_pow2_cap(14), 16)
  assert_eq(index_next_pow2_cap(15), 32)
  assert_eq(index_next_pow2_cap(100), 128)
  assert_eq(index_next_pow2_cap(MAX_DENSE_CAP), MAX_DENSE_BUCKETS)
  assert_eq(index_next_pow2_cap(MAX_DENSE_CAP + 1), MAX_DENSE_BUCKETS)

  assert_eq(index_reserve_target(10, -5), 10)
  assert_eq(index_reserve_target(10, 0), 10)
  assert_eq(index_reserve_target(10, 5), 15)
  assert_eq(index_reserve_target(10, 2147483647), MAX_DENSE_CAP)

  assert_eq(index_dense_next_cap(0, 1), 8)
  assert_eq(index_dense_next_cap(4, 5), 8)
  assert_eq(index_dense_next_cap(8, 9), 16)
  assert_eq(index_dense_next_cap(8, 50), 50)
  assert_eq(
    index_dense_next_cap(MAX_DENSE_CAP / 2 + 1, MAX_DENSE_CAP),
    MAX_DENSE_CAP,
  )

  assert_eq(index_next_bucket_cap(16, 4), 16)
  assert_eq(index_next_bucket_cap(16, 10), 32)
  assert_eq(
    index_next_bucket_cap(MAX_BUCKET_CAP, MAX_DENSE_CAP),
    MAX_BUCKET_CAP,
  )
}

///|
test "index_map_tombstone_compaction_reserve_and_set_slow_paths" {
  // Force same-capacity tombstone compaction via reserve AND via set slow path.
  let m : IndexMap[WbExactKey, Int32] = IndexMap([], capacity=14)
  assert_eq(m.bucket_cap, 16)
  assert_eq(m.entry_cap, 14)
  // Fill 14 colliding keys at bucket 0..13 (all have h = 0 -> h1 = 0, h2 = 0).
  for i in 0..<14 {
    ignore(m.set({ id: i, h: 0, }, i))
  }
  assert_index_map_invariants(m)
  // Remove keys 0..12 leaving key 13 at bucket 13 so buckets 0..12 become
  // CTRL_DELETED tombstones (since bucket 13 is occupied -> can_erase_to_empty is false).
  for i in 0..<13 {
    ignore(m.swap_remove({ id: i, h: 0, }))
  }
  assert_eq(m.len, 1)
  assert_index_map_invariants(m)
  // `reserve(4)` sees `additional > growth_left` with `target_buckets <= bucket_cap`
  // -> triggers `rebuild_sparse_in_place()` across both SIMD and scalar backends.
  m.growth_left = 0
  m.reserve(4)
  assert_eq(m.bucket_cap, 16)
  assert_eq(m.growth_left, 13)
  assert_index_map_invariants(m)

  // Now create tombstones again and hit `set`'s slow path on CTRL_EMPTY when
  // `growth_left == 0` -> triggers `ensure_insert_capacity` same-capacity compaction!
  for i in 100..<113 {
    ignore(m.set({ id: i, h: i, }, i))
  }
  // Remove 100..112 in reverse-unfriendly order to keep tombstones, then fill
  // remaining EMPTY slots with distinct hashes until growth_left == 0.
  for i in 100..<110 {
    ignore(m.swap_remove({ id: i, h: i, }))
  }
  m.growth_left = 0
  // Next insert at an EMPTY home bucket hits `c0 == CTRL_EMPTY` with `growth_left == 0`
  // -> calls `insert_new_at_bucket` -> `ensure_insert_capacity` (len < max_load/2 -> rebuild in place!).
  ignore(m.set({ id: 200, h: 15, }, 200))
  assert_eq(m.bucket_cap, 16)
  assert_index_map_invariants(m)

  // Also cover `c0 == CTRL_EMPTY` when `len == entry_cap` (growth_left > 0)
  // and `c0 == tag` when home bucket collides with another key of same tag!
  let m2 : IndexMap[WbExactKey, Int32] = IndexMap([], capacity=8)
  for i in 0..<8 {
    ignore(m2.set({ id: i, h: i, }, i))
  }
  // entry_cap == 8, len == 8, growth_left == 6, bucket 8 is CTRL_EMPTY:
  ignore(m2.set({ id: 8, h: 8, }, 8))
  // Home bucket 0 has h = 0 (tag = 0); insert another key with h = 0 (same tag, diff key!):
  ignore(m2.set({ id: 99, h: 0, }, 99))
  assert_eq(m2.get({ id: 99, h: 0, }), Some(99))
  assert_eq(m2.get({ id: 888, h: 0, }), None)
  assert_index_map_invariants(m2)

  // Verify clear() cleans tombstones and resets ever_erased even when len == 0.
  let m3 : IndexMap[WbExactKey, Int32] = IndexMap([], capacity=14)
  for i in 0..<5 {
    ignore(m3.set({ id: i, h: 0, }, i))
  }
  for i in 0..<5 {
    ignore(m3.swap_remove({ id: i, h: 0, }))
  }
  assert_eq(m3.len, 0)
  assert_true(m3.ever_erased)
  m3.clear()
  assert_false(m3.ever_erased)
  assert_eq(m3.growth_left, index_max_load(m3.bucket_cap))
  assert_index_map_invariants(m3)
}
