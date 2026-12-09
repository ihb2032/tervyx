// Zero-BigInt 32-bit `(lo, hi)` `Int32` hashing, fast-range, and `FilterKey`
// implementation for `SplitBlockBloom`, `BinaryFuse8`, and `BinaryFuse16` on
// `js`.
//
// Matches the 64-bit `UInt64` paths bit-for-bit without allocating any
// JavaScript `BigInt` objects during `Int32` filter inserts or queries.

///|
// DEFAULT_SEED (0xBDD89AA982704029) ^ PRIME64_1 (0x9E3779B185EBCA87)
const SEED_XOR_P1_LO : Int32 = 0x079B8AAE

///|
const SEED_XOR_P1_HI : Int32 = 0x23EFE318

///|
// Stafford Mix13 multiplier 1: 0xBF58476D1CE4E5B9
const MIX1_HI : Int32 = -1084733587 // 0xBF58476D

///|
const MIX1_LO : Int32 = 0x1CE4E5B9

///|
const MIX1_L0 : Int32 = 0xE5B9

///|
const MIX1_L1 : Int32 = 0x1CE4

///|
// Stafford Mix13 multiplier 2: 0x94D049BB133111EB
const MIX2_HI : Int32 = -1798288965 // 0x94D049BB

///|
const MIX2_LO : Int32 = 0x133111EB

///|
const MIX2_L0 : Int32 = 0x11EB

///|
const MIX2_L1 : Int32 = 0x1331

///|
const BFUSE_SIGN_BIT : Int32 = -2147483648 // 0x80000000

///|
#inline
fn lsr32(x : Int32, n : Int32) -> Int32 {
  (x.reinterpret_as_uint() >> n).reinterpret_as_int()
}

///|
/// Pure 32-bit `(lo, hi)` Stafford Mix13 matching `@hash.mix64` bit-for-bit
/// without allocating JavaScript `BigInt` objects.
#inline
fn js_mix64_pair(x_lo : Int32, x_hi : Int32) -> (Int32, Int32) {
  // Step 1: z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
  let z1_lo = x_lo ^ (lsr32(x_lo, 30) | (x_hi << 2))
  let z1_hi = x_hi ^ lsr32(x_hi, 30)
  let a0 = z1_lo & 0xFFFF
  let a1 = lsr32(z1_lo, 16)
  let p00 = a0 * MIX1_L0
  let p01 = a0 * MIX1_L1
  let p10 = a1 * MIX1_L0
  let mid1 = lsr32(p00, 16) + (p01 & 0xFFFF) + (p10 & 0xFFFF)
  let m1_lo = (p00 & 0xFFFF) | (mid1 << 16)
  let m1_hi = a1 * MIX1_L1 +
    lsr32(p01, 16) +
    lsr32(p10, 16) +
    (mid1 >> 16) +
    z1_lo * MIX1_HI +
    z1_hi * MIX1_LO
  // Step 2: z = (z ^ (z >> 27)) * 0x94D049BB133111EB
  let z2_lo = m1_lo ^ (lsr32(m1_lo, 27) | (m1_hi << 5))
  let z2_hi = m1_hi ^ lsr32(m1_hi, 27)
  let b0 = z2_lo & 0xFFFF
  let b1 = lsr32(z2_lo, 16)
  let q00 = b0 * MIX2_L0
  let q01 = b0 * MIX2_L1
  let q10 = b1 * MIX2_L0
  let mid2 = lsr32(q00, 16) + (q01 & 0xFFFF) + (q10 & 0xFFFF)
  let m2_lo = (q00 & 0xFFFF) | (mid2 << 16)
  let m2_hi = b1 * MIX2_L1 +
    lsr32(q01, 16) +
    lsr32(q10, 16) +
    (mid2 >> 16) +
    z2_lo * MIX2_HI +
    z2_hi * MIX2_LO
  // Step 3: z ^ (z >> 31)
  let h_lo = m2_lo ^ (lsr32(m2_lo, 31) | (m2_hi << 1))
  let h_hi = m2_hi ^ lsr32(m2_hi, 31)
  (h_lo, h_hi)
}

///|
/// Exact zero-BigInt `((h_hi.to_uint64() * limit.to_uint64()) >> 32).to_int()`
/// for `limit >= 0`.
#inline
fn bfuse_fastrange32(h_hi : UInt32, limit : Int32) -> Int32 {
  let a = h_hi.reinterpret_as_int()
  let a0 = a & 0xFFFF
  let a1 = lsr32(a, 16)
  let b0 = limit & 0xFFFF
  let b1 = lsr32(limit, 16)
  let p00 = a0 * b0
  let p01 = a0 * b1
  let p10 = a1 * b0
  let p11 = a1 * b1
  let mid = lsr32(p00, 16) + (p01 & 0xFFFF) + (p10 & 0xFFFF)
  p11 + lsr32(p01, 16) + lsr32(p10, 16) + lsr32(mid, 16)
}

///|
/// Pure 32-bit `(lo, hi)` Stafford Mix13 for `mix64(hash_int(value) + seed)`.
#inline
fn bfuse_mix64_int_seeded(
  value : Int32,
  seed_lo : Int32,
  seed_hi : Int32,
) -> (UInt32, Int32) {
  let (k_lo, k_hi) = js_mix64_pair(value ^ SEED_XOR_P1_LO, SEED_XOR_P1_HI)
  let s_lo = k_lo + seed_lo
  let carry = if (s_lo ^ BFUSE_SIGN_BIT) < (k_lo ^ BFUSE_SIGN_BIT) {
    1
  } else {
    0
  }
  let s_hi = k_hi + seed_hi + carry
  let (h_lo, h_hi) = js_mix64_pair(s_lo, s_hi)
  (h_hi.reinterpret_as_uint(), h_lo)
}

///|
pub impl FilterKey for Int32 with fn filter_hash(self) {
  @hash.hash_int(self)
}

///|
pub impl FilterKey for Int32 with fn insert_into_bloom(self, bloom) {
  let (h_lo, h_hi) = js_mix64_pair(self ^ SEED_XOR_P1_LO, SEED_XOR_P1_HI)
  bloom.insert_pair(h_hi.reinterpret_as_uint(), h_lo)
}

///|
pub impl FilterKey for Int32 with fn contains_in_bloom(self, bloom) {
  let (h_lo, h_hi) = js_mix64_pair(self ^ SEED_XOR_P1_LO, SEED_XOR_P1_HI)
  bloom.contains_pair(h_hi.reinterpret_as_uint(), h_lo)
}

///|
pub impl FilterKey for Int32 with fn contains_in_fuse8(self, fuse) {
  guard fuse.size > 0 else { return false }
  let (h_hi, h_lo) = bfuse_mix64_int_seeded(self, fuse.seed_lo, fuse.seed_hi)
  fuse.contains_mixed(h_hi, h_lo)
}

///|
pub impl FilterKey for Int32 with fn contains_in_fuse16(self, fuse) {
  guard fuse.size > 0 else { return false }
  let (h_hi, h_lo) = bfuse_mix64_int_seeded(self, fuse.seed_lo, fuse.seed_hi)
  fuse.contains_mixed(h_hi, h_lo)
}
