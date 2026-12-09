///|
test "wb_bytes_interner_multi_group_probe_and_collision_paths" {
  let pool = BytesInterner([], capacity=20)
  assert_eq(pool.bucket_cap, 32)

  let target = b"bytes_multi_group_target"
  let target_h = hash_bytes_view32(target)
  let target_tag = h2_tag(target_h)
  let pos0 = h1_index(target_h, pool.mask)
  let other_tag : Byte = if target_tag == b'\x01' { b'\x02' } else { b'\x01' }

  for k in 0..<16 {
    let dummy = Bytes::from_array([b'd', (k + 48).to_byte()])
    let idx = pool.items.length()
    pool.items.push(dummy)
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

  assert_eq(pool.find_dense_idx(target, target_h), -1)
  let empty_b = pool.find_empty_bucket(target_h)
  assert_eq(pool.ctrl.unsafe_get(empty_b), CTRL_EMPTY)

  let prep = pool.find_or_prepare_insert(target, target_h)
  assert_true(prep < 0)
  let dst = -(prep + 1)
  let target_idx = pool.items.length()
  pool.items.push(target)
  pool.hashes.push(target_h)
  pool.set_ctrl(dst, target_tag)
  pool.indices.unsafe_set(dst, target_idx)

  assert_eq(pool.find_dense_idx(target, target_h), target_idx)
  assert_eq(pool.find_or_prepare_insert(target, target_h), target_idx)
}
