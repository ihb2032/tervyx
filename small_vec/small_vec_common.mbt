// Formally verified shared capacity helper across `SmallVec4`, `SmallVec8`,
// `StaticVec`, and `SmallBitSet`.

///|
#inline
fn clamp_nonneg(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: res => clamp_nonneg_post(capacity, res),
} {
  if capacity < 0 {
    0
  } else {
    capacity
  }
}
