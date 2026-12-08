// Zero-BigInt 32-bit `(lo, hi)` `@hash.hash_int` implementation for `js`.
//
// Matches `@hash.hash_int(x)` (`mix64(u32(x) ^ DEFAULT_SEED ^ PRIME64_1)`)
// bit-for-bit without allocating any JavaScript `BigInt` objects.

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
#inline
fn lsr32(x : Int32, n : Int32) -> Int32 {
  (x.reinterpret_as_uint() >> n).reinterpret_as_int()
}

///|
/// Inserts a 32-bit signed integer hashed with bit-exact `@hash.hash_int`
/// using pure 32-bit integer arithmetic (zero `BigInt` allocations on `js`).
pub fn SplitBlockBloom::insert_int(
  self : SplitBlockBloom,
  value : Int32,
) -> Unit {
  // Step 1: z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
  let x_lo = value ^ SEED_XOR_P1_LO
  let x_hi = SEED_XOR_P1_HI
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
  self.insert_pair(h_hi.reinterpret_as_uint(), h_lo)
}

///|
/// Tests membership of a 32-bit signed integer hashed with bit-exact
/// `@hash.hash_int` using pure 32-bit integer arithmetic (zero `BigInt`
/// allocations on `js`).
pub fn SplitBlockBloom::contains_int(
  self : SplitBlockBloom,
  value : Int32,
) -> Bool {
  let x_lo = value ^ SEED_XOR_P1_LO
  let x_hi = SEED_XOR_P1_HI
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
  let h_lo = m2_lo ^ (lsr32(m2_lo, 31) | (m2_hi << 1))
  let h_hi = m2_hi ^ lsr32(m2_hi, 31)
  self.contains_pair(h_hi.reinterpret_as_uint(), h_lo)
}

///|
/// Inserts any `Hash` key by widening its 32-bit hash through bit-exact
/// `@hash.hash_int` (zero `BigInt` allocations on `js`).
pub fn[T : Hash] SplitBlockBloom::insert(
  self : SplitBlockBloom,
  value : T,
) -> Unit {
  self.insert_int(value.hash())
}

///|
/// Tests membership of any `Hash` key by widening its 32-bit hash through
/// bit-exact `@hash.hash_int` (zero `BigInt` allocations on `js`).
pub fn[T : Hash] SplitBlockBloom::contains(
  self : SplitBlockBloom,
  value : T,
) -> Bool {
  self.contains_int(value.hash())
}
