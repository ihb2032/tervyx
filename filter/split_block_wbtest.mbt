///|
test "wb_sbbf_verified_helpers" {
  assert_eq(sbbf_num_blocks(-5), 1)
  assert_eq(sbbf_num_blocks(0), 1)
  assert_eq(sbbf_num_blocks(1), 1)
  assert_eq(sbbf_num_blocks(2), 2)
  assert_eq(sbbf_num_blocks(3), 4)
  assert_eq(sbbf_num_blocks(17), 32)
  assert_eq(sbbf_num_blocks(SBBF_MAX_BLOCKS), SBBF_MAX_BLOCKS)
  assert_eq(sbbf_clamp_blocks(SBBF_MAX_BLOCKS + 100), SBBF_MAX_BLOCKS)

  assert_eq(sbbf_log2_aux(1, 1), 1)
  assert_eq(sbbf_log2_aux(2, 25), 25)
  assert_eq(sbbf_block_shift(1), 0)
  assert_eq(sbbf_block_shift(2), 31)
  assert_eq(sbbf_block_shift(4), 30)
  assert_eq(sbbf_block_shift(512), 23)
  assert_eq(sbbf_block_shift(SBBF_MAX_BLOCKS), 7)

  assert_eq(sbbf_word_index(0, 0, 1), 0)
  assert_eq(sbbf_word_index(3, 7, 4), 31)
  assert_eq(sbbf_block_bytes(1), 32)
  assert_eq(sbbf_block_bytes(4), 128)

  // Overflow clamp in sbbf_blocks_for without allocating 1 GiB
  assert_eq(sbbf_blocks_for(2_000_000_000, 0.000001), SBBF_MAX_BLOCKS)
}

///|
test "wb_sbbf_all_eight_short_circuit_lanes" {
  // Deterministically cover every single short-circuit lane (0..7) in
  // `contains_pair` by clearing exactly one lane's bit at a time.
  let h : UInt64 = 0x1234_5678_9ABC_DEF1UL
  let full = SplitBlockBloom::from_blocks(1)
  full.insert_hash(h)
  assert_true(full.contains_hash(h))

  for lane in 0..<8 {
    let partial = full.copy()
    partial.blocks.unsafe_set(lane, 0)
    assert_eq(partial.contains_hash(h), false)
  }
}
