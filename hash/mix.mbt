// ── Constants ─────────────────────────────────────────────────────────

///|
/// Default seed shared by the one-shot and streaming non-cryptographic hash
/// functions in this package.
pub const DEFAULT_SEED : UInt64 = 0xBDD89AA982704029UL

///|
const PRIME64_1 : UInt64 = 0x9E3779B185EBCA87UL

///|
const PRIME64_2 : UInt64 = 0xC2B2AE3D27D4EB4FUL

///|
const PRIME64_3 : UInt64 = 0x165667B19E3779F9UL

///|
const PRIME64_4 : UInt64 = 0x85EBCA77C2B2AE63UL

///|
const PRIME64_5 : UInt64 = 0x27D4EB2F165667C5UL

///|
fn rotl64(x : UInt64, r : Int32) -> UInt64 {
  (x << r) | (x >> (64 - r))
}

// ── Mixing & Primitive Hashing ────────────────────────────────────────

///|
/// Full-avalanche 64-bit bijective integer mixer (Stafford Mix13 / SplitMix64).
///
/// Runs in `O(1)` time (two 64-bit multiplies and three shifts) and maps every
/// distinct 64-bit input to a distinct 64-bit output. Suitable for scrambling
/// sequential integer keys and deriving hash table tags.
///
/// # Example
/// ```mbt check
/// test {
///   assert_not_eq(@hash.mix64(1UL), @hash.mix64(2UL))
///   assert_eq(@hash.mix64(42UL), @hash.mix64(42UL))
/// }
/// ```
pub fn mix64(x : UInt64) -> UInt64 {
  let z = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9UL
  let z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
/// Computes the exact 128-bit product of `a` and `b` and XOR-folds its low and
/// high 64-bit halves (`lo ^ hi`).
///
/// Runs in `O(1)` time using portable 32-bit partial products so results match
/// bit-for-bit across `wasm`, `wasm-gc`, `js`, and `native`.
///
/// # Example
/// ```mbt check
/// test {
///   inspect(@hash.fold_mul(7UL, 13UL), content="91")
///   inspect(@hash.fold_mul(1UL << 63, 2UL), content="1")
/// }
/// ```
pub fn fold_mul(a : UInt64, b : UInt64) -> UInt64 {
  let mask32 = 0xFFFFFFFFUL
  let a_lo = a & mask32
  let a_hi = a >> 32
  let b_lo = b & mask32
  let b_hi = b >> 32
  let p0 = a_lo * b_lo
  let p1 = a_lo * b_hi
  let p2 = a_hi * b_lo
  let p3 = a_hi * b_hi
  let mid = (p0 >> 32) + (p1 & mask32) + (p2 & mask32)
  let lo = (p0 & mask32) | (mid << 32)
  let hi = p3 + (p1 >> 32) + (p2 >> 32) + (mid >> 32)
  lo ^ hi
}

///|
/// Deterministic `O(1)` 64-bit non-cryptographic hash of a 32-bit integer.
///
/// # Example
/// ```mbt check
/// test {
///   assert_eq(@hash.hash_int(42), @hash.hash_int(42))
///   assert_not_eq(@hash.hash_int(42, seed=1UL), @hash.hash_int(42, seed=2UL))
/// }
/// ```
pub fn hash_int(x : Int32, seed~ : UInt64 = DEFAULT_SEED) -> UInt64 {
  mix64(x.reinterpret_as_uint().to_uint64() ^ seed ^ PRIME64_1)
}

///|
/// Deterministic `O(1)` 64-bit non-cryptographic hash of a 64-bit signed
/// integer.
///
/// # Example
/// ```mbt check
/// test {
///   assert_eq(@hash.hash_int64(-1L), @hash.hash_int64(-1L))
///   assert_not_eq(@hash.hash_int64(-1L), @hash.hash_int64(1L))
/// }
/// ```
pub fn hash_int64(x : Int64, seed~ : UInt64 = DEFAULT_SEED) -> UInt64 {
  mix64(x.reinterpret_as_uint64() ^ seed ^ PRIME64_2)
}

///|
/// Deterministic `O(1)` 64-bit non-cryptographic hash of a 64-bit unsigned
/// integer.
///
/// # Example
/// ```mbt check
/// test {
///   assert_eq(@hash.hash_uint64(99UL), @hash.hash_uint64(99UL))
///   assert_not_eq(@hash.hash_uint64(99UL), @hash.hash_uint64(100UL))
/// }
/// ```
pub fn hash_uint64(x : UInt64, seed~ : UInt64 = DEFAULT_SEED) -> UInt64 {
  mix64(x ^ seed ^ PRIME64_3)
}
