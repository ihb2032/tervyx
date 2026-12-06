// ── Byte & String Hashing ─────────────────────────────────────────────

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
  let x = (h ^ (h >> 33)) * PRIME64_2
  let x = (x ^ (x >> 29)) * PRIME64_3
  x ^ (x >> 32)
}

///|
/// Computes the 64-bit **XXH64** non-cryptographic hash of `data` in `O(n)`
/// time using four-stripe accumulation and zero-copy `u64le` loads.
///
/// Output matches the reference XXH64 specification bit-for-bit across `wasm`,
/// `wasm-gc`, `js`, and `native`. Not suitable for cryptographic integrity or
/// adversarial HashDoS protection.
///
/// # Example
/// ```mbt check
/// test {
///   inspect(@hash.hash_bytes(b"", seed=0UL), content="17241709254077376921")
///   inspect(@hash.hash_bytes(b"abc", seed=0UL), content="4952883123889572249")
/// }
/// ```
pub fn hash_bytes(data : BytesView, seed~ : UInt64 = DEFAULT_SEED) -> UInt64 {
  let buf = data.data()
  let start = data.start_offset()
  let len = data.length()
  let end = start + len
  let mut i = start
  let mut h = if len >= 32 {
    let mut v1 = seed + PRIME64_1 + PRIME64_2
    let mut v2 = seed + PRIME64_2
    let mut v3 = seed
    let mut v4 = seed - PRIME64_1
    let limit = end - 32
    while i <= limit {
      v1 = xxh64_round(v1, buf.unsafe_read_uint64_le(i))
      v2 = xxh64_round(v2, buf.unsafe_read_uint64_le(i + 8))
      v3 = xxh64_round(v3, buf.unsafe_read_uint64_le(i + 16))
      v4 = xxh64_round(v4, buf.unsafe_read_uint64_le(i + 24))
      i += 32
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
  while i + 8 <= end {
    h = rotl64(h ^ xxh64_round(0UL, buf.unsafe_read_uint64_le(i)), 27) *
      PRIME64_1 +
      PRIME64_4
    i += 8
  }
  if i + 4 <= end {
    h = rotl64(h ^ (buf.unsafe_read_uint32_le(i).to_uint64() * PRIME64_1), 23) *
      PRIME64_2 +
      PRIME64_3
    i += 4
  }
  while i < end {
    h = rotl64(h ^ (buf.unsafe_get(i).to_uint64() * PRIME64_5), 11) * PRIME64_1
    i += 1
  }
  xxh64_avalanche(h)
}

///|
fn read_str_u64(raw : String, off : Int32) -> UInt64 {
  raw.unsafe_get(off).to_uint64() |
  (raw.unsafe_get(off + 1).to_uint64() << 16) |
  (raw.unsafe_get(off + 2).to_uint64() << 32) |
  (raw.unsafe_get(off + 3).to_uint64() << 48)
}

///|
/// Computes a deterministic `O(n)` 64-bit non-cryptographic hash of `s` by
/// packing four UTF-16 code units per 64-bit lane without UTF-8 transcoding or
/// heap allocation.
///
/// # Example
/// ```mbt check
/// test {
///   let s = "hello tervyx"
///   assert_eq(@hash.hash_string(s), @hash.hash_string(s[0:12]))
///   assert_not_eq(@hash.hash_string("abc"), @hash.hash_string("abd"))
/// }
/// ```
pub fn hash_string(s : StringView, seed~ : UInt64 = DEFAULT_SEED) -> UInt64 {
  let raw = s.data()
  let start = s.start_offset()
  let len = s.length()
  let end = start + len
  let mut h = seed + PRIME64_5 + len.to_uint64()
  let mut i = start
  while i + 8 <= end {
    h = xxh64_round(h, read_str_u64(raw, i))
    h = xxh64_round(h, read_str_u64(raw, i + 4))
    i += 8
  }
  if i + 4 <= end {
    h = xxh64_round(h, read_str_u64(raw, i))
    i += 4
  }
  while i < end {
    h = rotl64(h ^ (raw.unsafe_get(i).to_uint64() * PRIME64_5), 11) * PRIME64_1
    i += 1
  }
  xxh64_avalanche(h)
}

// ── Streaming Hasher ──────────────────────────────────────────────────

///|
/// Incremental 64-bit non-cryptographic streaming hasher.
///
/// Variable-length writes (`write_bytes`, `write_string`) mix their lengths so
/// boundary splits such as `"ab" + "c"` vs `"a" + "bc"` hash distinctly.
///
/// # Example
/// ```mbt check
/// test {
///   let h = @hash.RapidHasher()
///   let d1 = h..write_string("user")..write_int(42).finish()
///   let h2 = @hash.RapidHasher::default()
///   let d2 = h2..write_string("user")..write_int(42).finish()
///   assert_eq(d1, d2)
/// }
/// ```
#derive(Debug)
pub struct RapidHasher {
  priv mut state : UInt64
}

///|
pub extend RapidHasher with Debug::{to_repr}

///|
pub extend RapidHasher with Default::{default}

///|
/// Creates a new `RapidHasher` initialized with `seed`.
pub fn RapidHasher::RapidHasher(seed~ : UInt64 = DEFAULT_SEED) -> RapidHasher {
  RapidHasher::{ state: seed + PRIME64_5, }
}

///|
pub impl Default for RapidHasher with fn default() {
  RapidHasher()
}

///|
/// Mixes a single byte into the hasher state in `O(1)` time.
pub fn RapidHasher::write_byte(self : RapidHasher, b : Byte) -> Unit {
  self.state = rotl64(self.state ^ (b.to_uint64() * PRIME64_5), 11) * PRIME64_1
}

///|
/// Mixes a 32-bit signed integer into the hasher state in `O(1)` time.
pub fn RapidHasher::write_int(self : RapidHasher, x : Int32) -> Unit {
  self.state = xxh64_round(self.state, x.reinterpret_as_uint().to_uint64())
}

///|
/// Mixes a 64-bit signed integer into the hasher state in `O(1)` time.
pub fn RapidHasher::write_int64(self : RapidHasher, x : Int64) -> Unit {
  self.state = xxh64_round(self.state, x.reinterpret_as_uint64())
}

///|
/// Mixes a 64-bit unsigned integer into the hasher state in `O(1)` time.
pub fn RapidHasher::write_uint64(self : RapidHasher, x : UInt64) -> Unit {
  self.state = xxh64_round(self.state, x)
}

///|
/// Mixes a length-delimited byte slice into the hasher state in `O(n)` time.
pub fn RapidHasher::write_bytes(self : RapidHasher, data : BytesView) -> Unit {
  let h = hash_bytes(data, seed=self.state)
  self.state = xxh64_merge_round(
    self.state + data.length().to_uint64(),
    h ^ PRIME64_3,
  )
}

///|
/// Mixes a length-delimited string view into the hasher state in `O(n)` time.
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
