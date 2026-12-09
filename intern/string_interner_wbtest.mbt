///|
test "wb_intern_verified_helpers_and_clamps" {
  assert_eq(intern_max_load(16), 14)
  assert_eq(intern_max_load(32), 28)
  assert_eq(intern_max_load(INTERN_MAX_BUCKETS), 234881024)

  assert_eq(intern_next_bucket_cap(0), 16)
  assert_eq(intern_next_bucket_cap(16), 32)
  assert_eq(intern_next_bucket_cap(INTERN_MAX_BUCKETS), INTERN_MAX_BUCKETS)

  assert_eq(intern_reserve_target(10, -5), 10)
  assert_eq(intern_reserve_target(10, 0), 10)
  assert_eq(intern_reserve_target(10, 5), 15)
  assert_eq(intern_reserve_target(10, 2147483647), INTERN_MAX_ENTRIES)

  assert_eq(intern_next_pow2_cap(-5), 0)
  assert_eq(intern_next_pow2_cap(0), 0)
  assert_eq(intern_next_pow2_cap(1), 16)
  assert_eq(intern_next_pow2_cap(14), 16)
  assert_eq(intern_next_pow2_cap(15), 32)
  assert_eq(intern_next_pow2_cap(INTERN_MAX_ENTRIES), INTERN_MAX_BUCKETS)
  assert_eq(intern_next_pow2_cap(INTERN_MAX_ENTRIES + 1), INTERN_MAX_BUCKETS)

  assert_eq(intern_clamp_entries(10), 10)
  assert_eq(intern_clamp_entries(INTERN_MAX_ENTRIES + 1), INTERN_MAX_ENTRIES)

  let max_sym = symbol_from_index(INTERN_MAX_ENTRIES - 1)
  assert_eq(max_sym.is_null(), false)
  assert_eq(max_sym.index(), INTERN_MAX_ENTRIES - 1)
}

///|
test "wb_intern_multi_group_probe_and_collision_paths" {
  // Construct a 32-bucket table with a completely full 16-bucket contiguous
  // window [0..16) so probing at pos0 = 0 deterministically exercises:
  // 1) home-bucket collision,
  // 2) SIMD / scalar tag-match with hash/string mismatch,
  // 3) advancing `stride += GROUP_WIDTH` past a full 16-byte group,
  // 4) finding a key or empty slot in the second group [16..32).
  let pool = StringInterner([], capacity=20)
  assert_eq(pool.bucket_cap, 32)

  // Fill buckets 0..16 with synthetic tag 0x55 (different from target) and
  // bucket 0 with target's H2 tag so home-bucket check mismatches on hash/str.
  let target = "multi_group_target"
  let target_h = hash_string_view32(target)
  let target_tag = h2_tag(target_h)
  let pos0 = h1_index(target_h, pool.mask)
  let other_tag : Byte = if target_tag == b'\x01' { b'\x02' } else { b'\x01' }

  // Populate 16 dummy strings in buckets [pos0 .. pos0 + 16) (mod 32)
  for k in 0..<16 {
    let dummy = "dummy_" + k.to_string()
    let idx = pool.strings.length()
    pool.strings.push(dummy)
    // Use same tag on k == 0 and k == 1 (home + inside group) with different hash
    let h = if k <= 1 {
      (target_tag.to_uint() << 25) | (k + 1).reinterpret_as_uint()
    } else {
      (other_tag.to_uint() << 25) | (k + 100).reinterpret_as_uint()
    }
    pool.hashes.push(h)
    let b = (pos0 + k) & pool.mask
    pool.set_ctrl(b, if k <= 1 { target_tag } else { other_tag })
    pool.indices.unsafe_set(b, idx)
  }

  // Missing lookup must cross the full first group into the second group!
  assert_eq(pool.find_dense_idx(target, target_h), -1)
  // find_empty_bucket must also cross the full first group!
  let empty_b = pool.find_empty_bucket(target_h)
  assert_eq(pool.ctrl.unsafe_get(empty_b), CTRL_EMPTY)

  // Now insert `target` via find_or_prepare_insert (crosses full group -> lands in group 2)
  let prep = pool.find_or_prepare_insert(target, target_h)
  assert_true(prep < 0)
  let dst = -(prep + 1)
  let target_idx = pool.strings.length()
  pool.strings.push(target)
  pool.hashes.push(target_h)
  pool.set_ctrl(dst, target_tag)
  pool.indices.unsafe_set(dst, target_idx)

  // Now both find_dense_idx and find_or_prepare_insert must cross group 1 and find target in group 2!
  assert_eq(pool.find_dense_idx(target, target_h), target_idx)
  assert_eq(pool.find_or_prepare_insert(target, target_h), target_idx)
}
