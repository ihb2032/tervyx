// Zero-BigInt 32-bit split XXH64 backend (`js`).
//
// On `js`, MoonBit lowers `UInt64` operations to heap-allocated `BigInt` calls
// (`BigInt.asUintN(64, ...)`) and `UInt32` additions to Float64 coercions.
// Splitting 64-bit words into signed 32-bit `Int32` `(lo, hi)` halves keeps
// additions (`| 0`) and multiplications (`Math.imul`) in V8 32-bit integer
// registers while remaining bit-for-bit identical to reference XXH64.
//
// SAFETY NOTE
// Every `unsafe_get` index in `read_i32_le`, `hash_bytes_impl`, and
// `hash_string_impl` is bounded by `[start, end)` from the owning view, with
// explicit stride guards (`32`, `8`, `4`, `1`) before every load.

///|
const P1_HI : Int32 = -1640531535 // 0x9E3779B1

///|
const P1_LO : Int32 = -2048144761 // 0x85EBCA87

///|
const P1_L0 : Int32 = 0xCA87

///|
const P1_L1 : Int32 = 0x85EB

///|
const P2_HI : Int32 = -1028477379 // 0xC2B2AE3D

///|
const P2_LO : Int32 = 0x27D4EB4F

///|
const P2_L0 : Int32 = 0xEB4F

///|
const P2_L1 : Int32 = 0x27D4

///|
const P3_HI : Int32 = 0x165667B1

///|
const P3_LO : Int32 = -1640531463 // 0x9E3779F9

///|
const P3_L0 : Int32 = 0x79F9

///|
const P3_L1 : Int32 = 0x9E37

///|
const P4_HI : Int32 = -2048144777 // 0x85EBCA77

///|
const P4_LO : Int32 = -1028477341 // 0xC2B2AE63

///|
const P5_HI : Int32 = 0x27D4EB2F

///|
const P5_LO : Int32 = 0x165667C5

///|
const P5_L0 : Int32 = 0x67C5

///|
const P5_L1 : Int32 = 0x1656

///|
const SIGN_BIT : Int32 = -2147483648 // 0x80000000

///|
fn lsr(x : Int32, n : Int32) -> Int32 {
  (x.reinterpret_as_uint() >> n).reinterpret_as_int()
}

///|
fn read_i32_le(buf : Bytes, idx : Int32) -> Int32 {
  buf.unsafe_get(idx).to_int() |
  (buf.unsafe_get(idx + 1).to_int() << 8) |
  (buf.unsafe_get(idx + 2).to_int() << 16) |
  (buf.unsafe_get(idx + 3).to_int() << 24)
}

///|
priv struct I64Acc {
  mut lo : Int32
  mut hi : Int32
}

///|
fn I64Acc::add(self : I64Acc, b_lo : Int32, b_hi : Int32) -> Unit {
  let a_lo = self.lo
  let lo = a_lo + b_lo
  let carry = if (lo ^ SIGN_BIT) < (a_lo ^ SIGN_BIT) { 1 } else { 0 }
  self.lo = lo
  self.hi = self.hi + b_hi + carry
}

///|
fn I64Acc::mul_const(
  self : I64Acc,
  b_lo : Int32,
  b_hi : Int32,
  b_l0 : Int32,
  b_l1 : Int32,
) -> Unit {
  let a_lo = self.lo
  let a_hi = self.hi
  let a0 = a_lo & 0xFFFF
  let a1 = lsr(a_lo, 16)
  let p00 = a0 * b_l0
  let p01 = a0 * b_l1
  let p10 = a1 * b_l0
  let mid = lsr(p00, 16) + (p01 & 0xFFFF) + (p10 & 0xFFFF)
  self.lo = (p00 & 0xFFFF) | (mid << 16)
  self.hi = a1 * b_l1 +
    lsr(p01, 16) +
    lsr(p10, 16) +
    (mid >> 16) +
    a_lo * b_hi +
    a_hi * b_lo
}

///|
fn I64Acc::rotl(self : I64Acc, r : Int32) -> Unit {
  let lo = self.lo
  let hi = self.hi
  let inv = 32 - r
  self.lo = (lo << r) | lsr(hi, inv)
  self.hi = (hi << r) | lsr(lo, inv)
}

///|
fn I64Acc::xxh64_round_lane(self : I64Acc, w_lo : Int32, w_hi : Int32) -> Unit {
  let w0 = w_lo & 0xFFFF
  let w1 = lsr(w_lo, 16)
  let m00 = w0 * P2_L0
  let m01 = w0 * P2_L1
  let m10 = w1 * P2_L0
  let mid1 = lsr(m00, 16) + (m01 & 0xFFFF) + (m10 & 0xFFFF)
  let m_lo = (m00 & 0xFFFF) | (mid1 << 16)
  let m_hi = w1 * P2_L1 +
    lsr(m01, 16) +
    lsr(m10, 16) +
    (mid1 >> 16) +
    w_lo * P2_HI +
    w_hi * P2_LO
  let a_lo = self.lo
  let s_lo = a_lo + m_lo
  let s_hi = self.hi +
    m_hi +
    (if (s_lo ^ SIGN_BIT) < (a_lo ^ SIGN_BIT) { 1 } else { 0 })
  let r_lo = (s_lo << 31) | lsr(s_hi, 1)
  let r_hi = (s_hi << 31) | lsr(s_lo, 1)
  let r0 = r_lo & 0xFFFF
  let r1 = lsr(r_lo, 16)
  let q00 = r0 * P1_L0
  let q01 = r0 * P1_L1
  let q10 = r1 * P1_L0
  let mid2 = lsr(q00, 16) + (q01 & 0xFFFF) + (q10 & 0xFFFF)
  self.lo = (q00 & 0xFFFF) | (mid2 << 16)
  self.hi = r1 * P1_L1 +
    lsr(q01, 16) +
    lsr(q10, 16) +
    (mid2 >> 16) +
    r_lo * P1_HI +
    r_hi * P1_LO
}

///|
fn I64Acc::merge_round(self : I64Acc, val_lo : Int32, val_hi : Int32) -> Unit {
  let tmp = I64Acc::{ lo: 0, hi: 0, }
  tmp.xxh64_round_lane(val_lo, val_hi)
  self.lo = self.lo ^ tmp.lo
  self.hi = self.hi ^ tmp.hi
  self.mul_const(P1_LO, P1_HI, P1_L0, P1_L1)
  self.add(P4_LO, P4_HI)
}

///|
fn I64Acc::avalanche_finish(self : I64Acc) -> UInt64 {
  // x ^= x >> 33
  self.lo = self.lo ^ lsr(self.hi, 1)
  self.mul_const(P2_LO, P2_HI, P2_L0, P2_L1)
  // x ^= x >> 29
  let lo = self.lo
  let hi = self.hi
  self.lo = lo ^ (lsr(lo, 29) | (hi << 3))
  self.hi = hi ^ lsr(hi, 29)
  self.mul_const(P3_LO, P3_HI, P3_L0, P3_L1)
  // x ^= x >> 32
  self.lo = self.lo ^ self.hi
  (self.hi.reinterpret_as_uint().to_uint64() << 32) |
  self.lo.reinterpret_as_uint().to_uint64()
}

///|
fn hash_bytes_impl(data : BytesView, seed : UInt64) -> UInt64 {
  let buf = data.data()
  let start = data.start_offset()
  let len = data.length()
  let end = start + len
  let mut seed_lo = 0
  let mut seed_hi = 0
  if seed != 0UL {
    seed_lo = seed.to_int()
    seed_hi = (seed >> 32).to_int()
  }
  let mut i = start
  let h = I64Acc::{ lo: seed_lo, hi: seed_hi, }
  if len >= 32 {
    let mut v1_lo = seed_lo + P1_LO
    let mut v1_hi = seed_hi +
      P1_HI +
      (if (v1_lo ^ SIGN_BIT) < (seed_lo ^ SIGN_BIT) { 1 } else { 0 })
    let v1_lo2 = v1_lo + P2_LO
    v1_hi = v1_hi +
      P2_HI +
      (if (v1_lo2 ^ SIGN_BIT) < (v1_lo ^ SIGN_BIT) { 1 } else { 0 })
    v1_lo = v1_lo2

    let mut v2_lo = seed_lo + P2_LO
    let mut v2_hi = seed_hi +
      P2_HI +
      (if (v2_lo ^ SIGN_BIT) < (seed_lo ^ SIGN_BIT) { 1 } else { 0 })

    let mut v3_lo = seed_lo
    let mut v3_hi = seed_hi

    let v4_borrow = if (seed_lo ^ SIGN_BIT) < (P1_LO ^ SIGN_BIT) {
      1
    } else {
      0
    }
    let mut v4_lo = seed_lo - P1_LO
    let mut v4_hi = seed_hi - P1_HI - v4_borrow

    let limit = end - 32
    while i <= limit {
      // Lane 1
      let w1_lo = read_i32_le(buf, i)
      let w1_hi = read_i32_le(buf, i + 4)
      let a1_0 = w1_lo & 0xFFFF
      let a1_1 = lsr(w1_lo, 16)
      let m1_00 = a1_0 * P2_L0
      let m1_01 = a1_0 * P2_L1
      let m1_10 = a1_1 * P2_L0
      let mid1_a = lsr(m1_00, 16) + (m1_01 & 0xFFFF) + (m1_10 & 0xFFFF)
      let p1_lo = (m1_00 & 0xFFFF) | (mid1_a << 16)
      let p1_hi = a1_1 * P2_L1 +
        lsr(m1_01, 16) +
        lsr(m1_10, 16) +
        (mid1_a >> 16) +
        w1_lo * P2_HI +
        w1_hi * P2_LO
      let s1_lo = v1_lo + p1_lo
      let s1_hi = v1_hi +
        p1_hi +
        (if (s1_lo ^ SIGN_BIT) < (v1_lo ^ SIGN_BIT) { 1 } else { 0 })
      let r1_lo = (s1_lo << 31) | lsr(s1_hi, 1)
      let r1_hi = (s1_hi << 31) | lsr(s1_lo, 1)
      let b1_0 = r1_lo & 0xFFFF
      let b1_1 = lsr(r1_lo, 16)
      let q1_00 = b1_0 * P1_L0
      let q1_01 = b1_0 * P1_L1
      let q1_10 = b1_1 * P1_L0
      let mid1_b = lsr(q1_00, 16) + (q1_01 & 0xFFFF) + (q1_10 & 0xFFFF)
      v1_lo = (q1_00 & 0xFFFF) | (mid1_b << 16)
      v1_hi = b1_1 * P1_L1 +
        lsr(q1_01, 16) +
        lsr(q1_10, 16) +
        (mid1_b >> 16) +
        r1_lo * P1_HI +
        r1_hi * P1_LO

      // Lane 2
      let w2_lo = read_i32_le(buf, i + 8)
      let w2_hi = read_i32_le(buf, i + 12)
      let a2_0 = w2_lo & 0xFFFF
      let a2_1 = lsr(w2_lo, 16)
      let m2_00 = a2_0 * P2_L0
      let m2_01 = a2_0 * P2_L1
      let m2_10 = a2_1 * P2_L0
      let mid2_a = lsr(m2_00, 16) + (m2_01 & 0xFFFF) + (m2_10 & 0xFFFF)
      let p2_lo = (m2_00 & 0xFFFF) | (mid2_a << 16)
      let p2_hi = a2_1 * P2_L1 +
        lsr(m2_01, 16) +
        lsr(m2_10, 16) +
        (mid2_a >> 16) +
        w2_lo * P2_HI +
        w2_hi * P2_LO
      let s2_lo = v2_lo + p2_lo
      let s2_hi = v2_hi +
        p2_hi +
        (if (s2_lo ^ SIGN_BIT) < (v2_lo ^ SIGN_BIT) { 1 } else { 0 })
      let r2_lo = (s2_lo << 31) | lsr(s2_hi, 1)
      let r2_hi = (s2_hi << 31) | lsr(s2_lo, 1)
      let b2_0 = r2_lo & 0xFFFF
      let b2_1 = lsr(r2_lo, 16)
      let q2_00 = b2_0 * P1_L0
      let q2_01 = b2_0 * P1_L1
      let q2_10 = b2_1 * P1_L0
      let mid2_b = lsr(q2_00, 16) + (q2_01 & 0xFFFF) + (q2_10 & 0xFFFF)
      v2_lo = (q2_00 & 0xFFFF) | (mid2_b << 16)
      v2_hi = b2_1 * P1_L1 +
        lsr(q2_01, 16) +
        lsr(q2_10, 16) +
        (mid2_b >> 16) +
        r2_lo * P1_HI +
        r2_hi * P1_LO

      // Lane 3
      let w3_lo = read_i32_le(buf, i + 16)
      let w3_hi = read_i32_le(buf, i + 20)
      let a3_0 = w3_lo & 0xFFFF
      let a3_1 = lsr(w3_lo, 16)
      let m3_00 = a3_0 * P2_L0
      let m3_01 = a3_0 * P2_L1
      let m3_10 = a3_1 * P2_L0
      let mid3_a = lsr(m3_00, 16) + (m3_01 & 0xFFFF) + (m3_10 & 0xFFFF)
      let p3_lo = (m3_00 & 0xFFFF) | (mid3_a << 16)
      let p3_hi = a3_1 * P2_L1 +
        lsr(m3_01, 16) +
        lsr(m3_10, 16) +
        (mid3_a >> 16) +
        w3_lo * P2_HI +
        w3_hi * P2_LO
      let s3_lo = v3_lo + p3_lo
      let s3_hi = v3_hi +
        p3_hi +
        (if (s3_lo ^ SIGN_BIT) < (v3_lo ^ SIGN_BIT) { 1 } else { 0 })
      let r3_lo = (s3_lo << 31) | lsr(s3_hi, 1)
      let r3_hi = (s3_hi << 31) | lsr(s3_lo, 1)
      let b3_0 = r3_lo & 0xFFFF
      let b3_1 = lsr(r3_lo, 16)
      let q3_00 = b3_0 * P1_L0
      let q3_01 = b3_0 * P1_L1
      let q3_10 = b3_1 * P1_L0
      let mid3_b = lsr(q3_00, 16) + (q3_01 & 0xFFFF) + (q3_10 & 0xFFFF)
      v3_lo = (q3_00 & 0xFFFF) | (mid3_b << 16)
      v3_hi = b3_1 * P1_L1 +
        lsr(q3_01, 16) +
        lsr(q3_10, 16) +
        (mid3_b >> 16) +
        r3_lo * P1_HI +
        r3_hi * P1_LO

      // Lane 4
      let w4_lo = read_i32_le(buf, i + 24)
      let w4_hi = read_i32_le(buf, i + 28)
      let a4_0 = w4_lo & 0xFFFF
      let a4_1 = lsr(w4_lo, 16)
      let m4_00 = a4_0 * P2_L0
      let m4_01 = a4_0 * P2_L1
      let m4_10 = a4_1 * P2_L0
      let mid4_a = lsr(m4_00, 16) + (m4_01 & 0xFFFF) + (m4_10 & 0xFFFF)
      let p4_lo = (m4_00 & 0xFFFF) | (mid4_a << 16)
      let p4_hi = a4_1 * P2_L1 +
        lsr(m4_01, 16) +
        lsr(m4_10, 16) +
        (mid4_a >> 16) +
        w4_lo * P2_HI +
        w4_hi * P2_LO
      let s4_lo = v4_lo + p4_lo
      let s4_hi = v4_hi +
        p4_hi +
        (if (s4_lo ^ SIGN_BIT) < (v4_lo ^ SIGN_BIT) { 1 } else { 0 })
      let r4_lo = (s4_lo << 31) | lsr(s4_hi, 1)
      let r4_hi = (s4_hi << 31) | lsr(s4_lo, 1)
      let b4_0 = r4_lo & 0xFFFF
      let b4_1 = lsr(r4_lo, 16)
      let q4_00 = b4_0 * P1_L0
      let q4_01 = b4_0 * P1_L1
      let q4_10 = b4_1 * P1_L0
      let mid4_b = lsr(q4_00, 16) + (q4_01 & 0xFFFF) + (q4_10 & 0xFFFF)
      v4_lo = (q4_00 & 0xFFFF) | (mid4_b << 16)
      v4_hi = b4_1 * P1_L1 +
        lsr(q4_01, 16) +
        lsr(q4_10, 16) +
        (mid4_b >> 16) +
        r4_lo * P1_HI +
        r4_hi * P1_LO

      i += 32
    }

    h.lo = (v1_lo << 1) | lsr(v1_hi, 31)
    h.hi = (v1_hi << 1) | lsr(v1_lo, 31)
    h.add((v2_lo << 7) | lsr(v2_hi, 25), (v2_hi << 7) | lsr(v2_lo, 25))
    h.add((v3_lo << 12) | lsr(v3_hi, 20), (v3_hi << 12) | lsr(v3_lo, 20))
    h.add((v4_lo << 18) | lsr(v4_hi, 14), (v4_hi << 18) | lsr(v4_lo, 14))
    h.merge_round(v1_lo, v1_hi)
    h.merge_round(v2_lo, v2_hi)
    h.merge_round(v3_lo, v3_hi)
    h.merge_round(v4_lo, v4_hi)
  } else {
    h.add(P5_LO, P5_HI)
  }
  h.add(len, 0)
  let tmp = I64Acc::{ lo: 0, hi: 0, }
  while i + 8 <= end {
    tmp.lo = 0
    tmp.hi = 0
    tmp.xxh64_round_lane(read_i32_le(buf, i), read_i32_le(buf, i + 4))
    h.lo = h.lo ^ tmp.lo
    h.hi = h.hi ^ tmp.hi
    h.rotl(27)
    h.mul_const(P1_LO, P1_HI, P1_L0, P1_L1)
    h.add(P4_LO, P4_HI)
    i += 8
  }
  if i + 4 <= end {
    tmp.lo = read_i32_le(buf, i)
    tmp.hi = 0
    tmp.mul_const(P1_LO, P1_HI, P1_L0, P1_L1)
    h.lo = h.lo ^ tmp.lo
    h.hi = h.hi ^ tmp.hi
    h.rotl(23)
    h.mul_const(P2_LO, P2_HI, P2_L0, P2_L1)
    h.add(P3_LO, P3_HI)
    i += 4
  }
  while i < end {
    tmp.lo = buf.unsafe_get(i).to_int()
    tmp.hi = 0
    tmp.mul_const(P5_LO, P5_HI, P5_L0, P5_L1)
    h.lo = h.lo ^ tmp.lo
    h.hi = h.hi ^ tmp.hi
    h.rotl(11)
    h.mul_const(P1_LO, P1_HI, P1_L0, P1_L1)
    i += 1
  }
  h.avalanche_finish()
}

///|
fn hash_string_impl(s : StringView, seed : UInt64) -> UInt64 {
  let raw = s.data()
  let start = s.start_offset()
  let len = s.length()
  let end = start + len
  let mut seed_lo = 0
  let mut seed_hi = 0
  if seed != 0UL {
    seed_lo = seed.to_int()
    seed_hi = (seed >> 32).to_int()
  }
  let h = I64Acc::{ lo: seed_lo, hi: seed_hi, }
  h.add(P5_LO, P5_HI)
  h.add(len, 0)
  let mut i = start
  while i + 8 <= end {
    let w1_lo = raw.unsafe_get(i).to_int() |
      (raw.unsafe_get(i + 1).to_int() << 16)
    let w1_hi = raw.unsafe_get(i + 2).to_int() |
      (raw.unsafe_get(i + 3).to_int() << 16)
    h.xxh64_round_lane(w1_lo, w1_hi)
    let w2_lo = raw.unsafe_get(i + 4).to_int() |
      (raw.unsafe_get(i + 5).to_int() << 16)
    let w2_hi = raw.unsafe_get(i + 6).to_int() |
      (raw.unsafe_get(i + 7).to_int() << 16)
    h.xxh64_round_lane(w2_lo, w2_hi)
    i += 8
  }
  if i + 4 <= end {
    let w_lo = raw.unsafe_get(i).to_int() |
      (raw.unsafe_get(i + 1).to_int() << 16)
    let w_hi = raw.unsafe_get(i + 2).to_int() |
      (raw.unsafe_get(i + 3).to_int() << 16)
    h.xxh64_round_lane(w_lo, w_hi)
    i += 4
  }
  let tmp = I64Acc::{ lo: 0, hi: 0, }
  while i < end {
    tmp.lo = raw.unsafe_get(i).to_int()
    tmp.hi = 0
    tmp.mul_const(P5_LO, P5_HI, P5_L0, P5_L1)
    h.lo = h.lo ^ tmp.lo
    h.hi = h.hi ^ tmp.hi
    h.rotl(11)
    h.mul_const(P1_LO, P1_HI, P1_L0, P1_L1)
    i += 1
  }
  h.avalanche_finish()
}
