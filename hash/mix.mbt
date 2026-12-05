///|
/// Default seed for non-cryptographic hashing functions in this package.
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

///|
/// Full-avalanche 64-bit bijective integer mixer (Stafford Mix13 / SplitMix64).
/// Suitable for scrambling sequential integer keys and deriving SwissTable H1/H2.
pub fn mix64(x : UInt64) -> UInt64 {
  let mut z = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
/// Computes the 128-bit product of `a` and `b` and XOR-folds the low and high
/// 64-bit halves (`lo ^ hi`). Portable across all backends.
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
/// Fast 64-bit non-cryptographic hash of a 32-bit signed integer.
pub fn hash_int(x : Int32, seed~ : UInt64 = DEFAULT_SEED) -> UInt64 {
  mix64(x.reinterpret_as_uint().to_uint64() ^ seed ^ PRIME64_1)
}

///|
/// Fast 64-bit non-cryptographic hash of a 64-bit signed integer.
pub fn hash_int64(x : Int64, seed~ : UInt64 = DEFAULT_SEED) -> UInt64 {
  mix64(x.reinterpret_as_uint64() ^ seed ^ PRIME64_2)
}

///|
/// Fast 64-bit non-cryptographic hash of a 64-bit unsigned integer.
pub fn hash_uint64(x : UInt64, seed~ : UInt64 = DEFAULT_SEED) -> UInt64 {
  mix64(x ^ seed ^ PRIME64_3)
}
