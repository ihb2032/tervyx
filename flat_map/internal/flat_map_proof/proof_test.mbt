///|
test "flat_map_proof SwissTable and capacity kernels" {
  assert_eq(@flat_map_proof.swiss_max_load(16), 14)
  assert_eq(@flat_map_proof.swiss_max_load(32), 28)
  assert_eq(@flat_map_proof.swiss_max_load(64), 56)
  assert_eq(@flat_map_proof.swiss_next_pow2_cap(-5), 0)
  assert_eq(@flat_map_proof.swiss_next_pow2_cap(0), 0)
  assert_eq(@flat_map_proof.swiss_next_pow2_cap(1), 16)
  assert_eq(@flat_map_proof.swiss_next_pow2_cap(14), 16)
  assert_eq(@flat_map_proof.swiss_next_pow2_cap(15), 32)
  assert_eq(@flat_map_proof.swiss_next_pow2_cap(28), 32)
  assert_eq(@flat_map_proof.swiss_next_pow2_cap(29), 64)
  assert_eq(@flat_map_proof.clamp_nonneg(-3), 0)
  assert_eq(@flat_map_proof.clamp_nonneg(0), 0)
  assert_eq(@flat_map_proof.clamp_nonneg(12), 12)
}
