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
/// time using four-stripe accumulation and direct-offset loads (native 64-bit
/// ops on `wasm`/`wasm-gc`/`native`, zero-`BigInt` 32-bit `(lo, hi)` ops on
/// `js`).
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
  hash_bytes_impl(data, seed)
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
  hash_string_impl(s, seed)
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
