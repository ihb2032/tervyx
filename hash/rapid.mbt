///|
fn xxh64_round(acc : UInt64, lane : UInt64) -> UInt64 {
  rotl64(acc + lane * PRIME64_2, 31) * PRIME64_1
}

///|
fn xxh64_merge_round(acc : UInt64, val : UInt64) -> UInt64 {
  (acc ^ xxh64_round(0UL, val)) * PRIME64_1 + PRIME64_4
}

///|
fn xxh64_avalanche(h : UInt64) -> UInt64 {
  let mut x = h
  x = (x ^ (x >> 33)) * PRIME64_2
  x = (x ^ (x >> 29)) * PRIME64_3
  x ^ (x >> 32)
}

///|
/// Fast 64-bit non-cryptographic hash for arbitrary byte slices
/// (XXH64 4-stripe 64-bit accumulator using zero-copy `u64le` loads).
///
/// Deterministic across `wasm`, `wasm-gc`, `js`, and `native` targets.
/// Not suitable for cryptographic integrity or adversarial HashDoS protection.
pub fn hash_bytes(data : BytesView, seed~ : UInt64 = DEFAULT_SEED) -> UInt64 {
  let len = data.length()
  let mut cur = data
  let mut h = if len >= 32 {
    let mut v1 = seed + PRIME64_1 + PRIME64_2
    let mut v2 = seed + PRIME64_2
    let mut v3 = seed
    let mut v4 = seed - PRIME64_1
    while cur is [u64le(w1), u64le(w2), u64le(w3), u64le(w4), .. rest] {
      v1 = xxh64_round(v1, w1)
      v2 = xxh64_round(v2, w2)
      v3 = xxh64_round(v3, w3)
      v4 = xxh64_round(v4, w4)
      cur = rest
    }
    let acc = rotl64(v1, 1) + rotl64(v2, 7) + rotl64(v3, 12) + rotl64(v4, 18)
    let acc = xxh64_merge_round(acc, v1)
    let acc = xxh64_merge_round(acc, v2)
    let acc = xxh64_merge_round(acc, v3)
    xxh64_merge_round(acc, v4)
  } else {
    seed + PRIME64_5
  }
  h = h + len.to_uint64()
  while cur is [u64le(k1), .. rest] {
    h = rotl64(h ^ xxh64_round(0UL, k1), 27) * PRIME64_1 + PRIME64_4
    cur = rest
  }
  if cur is [u32le(k1), .. rest] {
    h = rotl64(h ^ (k1.to_uint64() * PRIME64_1), 23) * PRIME64_2 + PRIME64_3
    cur = rest
  }
  for b in cur {
    h = rotl64(h ^ (b.to_uint64() * PRIME64_5), 11) * PRIME64_1
  }
  xxh64_avalanche(h)
}

///|
fn read_str_u64(s : StringView, off : Int32) -> UInt64 {
  s.unsafe_get(off).to_uint64() |
  (s.unsafe_get(off + 1).to_uint64() << 16) |
  (s.unsafe_get(off + 2).to_uint64() << 32) |
  (s.unsafe_get(off + 3).to_uint64() << 48)
}

///|
/// Fast 64-bit non-cryptographic hash for MoonBit strings (`StringView`),
/// hashing UTF-16 code units directly without intermediate byte allocation.
pub fn hash_string(s : StringView, seed~ : UInt64 = DEFAULT_SEED) -> UInt64 {
  let len = s.length()
  let mut h = seed + PRIME64_5 + len.to_uint64()
  let mut i = 0
  while i + 8 <= len {
    h = xxh64_round(h, read_str_u64(s, i))
    h = xxh64_round(h, read_str_u64(s, i + 4))
    i += 8
  }
  if i + 4 <= len {
    h = xxh64_round(h, read_str_u64(s, i))
    i += 4
  }
  while i < len {
    h = rotl64(h ^ (s.unsafe_get(i).to_uint64() * PRIME64_5), 11) * PRIME64_1
    i += 1
  }
  xxh64_avalanche(h)
}

///|
/// Incremental 64-bit non-cryptographic streaming hasher.
pub struct RapidHasher {
  priv mut state : UInt64
}

///|
/// Creates a new `RapidHasher` initialized with `seed`.
pub fn RapidHasher::new(seed~ : UInt64 = DEFAULT_SEED) -> RapidHasher {
  RapidHasher::{ state: seed + PRIME64_5, }
}

///|
/// Mixes a single byte into the hasher state.
pub fn RapidHasher::write_byte(self : RapidHasher, b : Byte) -> Unit {
  self.state = rotl64(self.state ^ (b.to_uint64() * PRIME64_5), 11) * PRIME64_1
}

///|
/// Mixes a 32-bit signed integer into the hasher state.
pub fn RapidHasher::write_int(self : RapidHasher, x : Int32) -> Unit {
  self.state = xxh64_round(self.state, x.reinterpret_as_uint().to_uint64())
}

///|
/// Mixes a 64-bit signed integer into the hasher state.
pub fn RapidHasher::write_int64(self : RapidHasher, x : Int64) -> Unit {
  self.state = xxh64_round(self.state, x.reinterpret_as_uint64())
}

///|
/// Mixes a 64-bit unsigned integer into the hasher state.
pub fn RapidHasher::write_uint64(self : RapidHasher, x : UInt64) -> Unit {
  self.state = xxh64_round(self.state, x)
}

///|
/// Mixes a length-delimited byte slice into the hasher state.
pub fn RapidHasher::write_bytes(self : RapidHasher, data : BytesView) -> Unit {
  let h = hash_bytes(data, seed=self.state)
  self.state = xxh64_merge_round(
    self.state + data.length().to_uint64(),
    h ^ PRIME64_3,
  )
}

///|
/// Mixes a length-delimited string view into the hasher state.
pub fn RapidHasher::write_string(self : RapidHasher, s : StringView) -> Unit {
  let h = hash_string(s, seed=self.state)
  self.state = xxh64_merge_round(
    self.state + s.length().to_uint64(),
    h ^ PRIME64_4,
  )
}

///|
/// Finalizes and returns the 64-bit hash digest without mutating the hasher.
pub fn RapidHasher::finish(self : RapidHasher) -> UInt64 {
  xxh64_avalanche(self.state)
}
