// Formally verified bit-addressing and capacity clamping helpers shared across
// all backends.

///|
fn clamp_nonneg(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: res => res >= 0 && (capacity >= 0 → res == capacity),
} {
  if capacity < 0 {
    0
  } else {
    capacity
  }
}

///|
fn bitset_words_for(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: words => bitset_words_ok(capacity, words),
} {
  if capacity <= 64 {
    0
  } else {
    (capacity + 63) / 64
  }
}

///|
fn bitset_addr(
  bit : Int32,
) -> (Int32, Int32) where {
  proof_require: bit >= 0,
  proof_ensure: res => bitset_addr_ok(bit, res),
} {
  (bit / 64, bit % 64)
}
