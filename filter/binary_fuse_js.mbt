// Zero-BigInt 32-bit `(lo, hi)` fast-range and integer lookup paths for
// `BinaryFuse8` and `BinaryFuse16` on `js`.
//
// Matches the 64-bit `UInt64` lookup path bit-for-bit without allocating any
// JavaScript `BigInt` objects during `contains_int` or `contains`.

///|
const BFUSE_SIGN_BIT : Int32 = -2147483648 // 0x80000000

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
/// Pure 32-bit `(lo, hi)` Stafford Mix13 returning `(h_hi, h_lo)` via out-free
/// helper for `mix64(hash_int(value) + seed)`.
#inline
fn bfuse_mix64_int_seeded(
  value : Int32,
  seed_lo : Int32,
  seed_hi : Int32,
) -> (UInt32, Int32) {
  // First mix64 for `@hash.hash_int(value)`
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
  let k_lo = m2_lo ^ (lsr32(m2_lo, 31) | (m2_hi << 1))
  let k_hi = m2_hi ^ lsr32(m2_hi, 31)

  // Add filter seed (64-bit wrapping add)
  let s_lo = k_lo + seed_lo
  let carry = if (s_lo ^ BFUSE_SIGN_BIT) < (k_lo ^ BFUSE_SIGN_BIT) {
    1
  } else {
    0
  }
  let s_hi = k_hi + seed_hi + carry

  // Second mix64 for `mix64(k + seed)`
  let w1_lo = s_lo ^ (lsr32(s_lo, 30) | (s_hi << 2))
  let w1_hi = s_hi ^ lsr32(s_hi, 30)
  let c0 = w1_lo & 0xFFFF
  let c1 = lsr32(w1_lo, 16)
  let r00 = c0 * MIX1_L0
  let r01 = c0 * MIX1_L1
  let r10 = c1 * MIX1_L0
  let mid3 = lsr32(r00, 16) + (r01 & 0xFFFF) + (r10 & 0xFFFF)
  let n1_lo = (r00 & 0xFFFF) | (mid3 << 16)
  let n1_hi = c1 * MIX1_L1 +
    lsr32(r01, 16) +
    lsr32(r10, 16) +
    (mid3 >> 16) +
    w1_lo * MIX1_HI +
    w1_hi * MIX1_LO
  let w2_lo = n1_lo ^ (lsr32(n1_lo, 27) | (n1_hi << 5))
  let w2_hi = n1_hi ^ lsr32(n1_hi, 27)
  let d0 = w2_lo & 0xFFFF
  let d1 = lsr32(w2_lo, 16)
  let t00 = d0 * MIX2_L0
  let t01 = d0 * MIX2_L1
  let t10 = d1 * MIX2_L0
  let mid4 = lsr32(t00, 16) + (t01 & 0xFFFF) + (t10 & 0xFFFF)
  let n2_lo = (t00 & 0xFFFF) | (mid4 << 16)
  let n2_hi = d1 * MIX2_L1 +
    lsr32(t01, 16) +
    lsr32(t10, 16) +
    (mid4 >> 16) +
    w2_lo * MIX2_HI +
    w2_hi * MIX2_LO
  let h_lo = n2_lo ^ (lsr32(n2_lo, 31) | (n2_hi << 1))
  let h_hi = n2_hi ^ lsr32(n2_hi, 31)
  (h_hi.reinterpret_as_uint(), h_lo)
}

///|
/// Tests membership of a 32-bit signed integer hashed with bit-exact
/// `@hash.hash_int` using pure 32-bit arithmetic (zero `BigInt` on `js`).
pub fn BinaryFuse8::contains_int(self : BinaryFuse8, value : Int32) -> Bool {
  guard self.size > 0 else { return false }
  let (h_hi, h_lo) = bfuse_mix64_int_seeded(value, self.seed_lo, self.seed_hi)
  self.contains_mixed(h_hi, h_lo)
}

///|
/// Tests membership of any `Hash` key using zero-`BigInt` 32-bit hashing on
/// `js`.
pub fn[T : Hash] BinaryFuse8::contains(self : BinaryFuse8, value : T) -> Bool {
  self.contains_int(value.hash())
}

///|
/// Tests membership of a 32-bit signed integer hashed with bit-exact
/// `@hash.hash_int` using pure 32-bit arithmetic (zero `BigInt` on `js`).
pub fn BinaryFuse16::contains_int(self : BinaryFuse16, value : Int32) -> Bool {
  guard self.size > 0 else { return false }
  let (h_hi, h_lo) = bfuse_mix64_int_seeded(value, self.seed_lo, self.seed_hi)
  self.contains_mixed(h_hi, h_lo)
}

///|
/// Tests membership of any `Hash` key using zero-`BigInt` 32-bit hashing on
/// `js`.
pub fn[T : Hash] BinaryFuse16::contains(self : BinaryFuse16, value : T) -> Bool {
  self.contains_int(value.hash())
}
