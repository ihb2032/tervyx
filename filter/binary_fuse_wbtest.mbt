///|
test "wb_bfuse_verified_helpers_and_boundaries" {
  // Z3-proved segment & slot base helpers
  assert_eq(bfuse_seg_count_len(1, 4), 4)
  assert_eq(bfuse_seg_count_len(10, 128), 1280)
  assert_eq(bfuse_array_len(4, 4), 12)
  assert_eq(bfuse_array_len(1280, 128), 1536)
  assert_eq(bfuse_h1_base(0, 128, 1280), 128)
  assert_eq(bfuse_h1_base(1279, 128, 1280), 1407)
  assert_eq(bfuse_h2_base(0, 128, 1280), 256)
  assert_eq(bfuse_h2_base(1279, 128, 1280), 1535)

  // Parameter boundaries (n=1, large n > 1e6, huge n clamping exp > 18)
  assert_eq(bfuse_segment_length(1), 4)
  assert_eq(bfuse_segment_length(10000), 512)
  assert_eq(bfuse_segment_length(2_000_000_000), 262144)
  assert_eq(bfuse_size_factor(1), 1.125)
  assert_eq(bfuse_size_factor(2_000_000), 1.125)
  assert_true(bfuse_check_size(1000))
  assert_eq(bfuse_check_size(BFUSE_MAX_KEYS + 1), false)

  // Deterministic retry-exhaustion None path for both BinaryFuse8 & BinaryFuse16
  // (duplicates cannot peel on attempt 0; max_retries=1 stops before attempt 1).
  assert_eq(BinaryFuse8::from_hashes_with_limit([7UL, 7UL], 1), None)
  assert_eq(BinaryFuse16::from_hashes_with_limit([7UL, 7UL], 1), None)
  assert_eq(BinaryFuse8::from_hashes_with_limit([7UL], 0), None)
  assert_eq(BinaryFuse16::from_hashes_with_limit([7UL], 0), None)
}
