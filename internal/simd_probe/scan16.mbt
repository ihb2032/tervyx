// SAFETY NOTE
// `load_fixed16` and `load_bytes_view16` perform unchecked 16-byte SIMD vector
// loads. Every caller must guarantee `offset >= 0 && offset + 16 <= length`.

///|
/// Broadcasts a single byte across all 16 lanes of a `V128` vector.
#inline
pub fn splat_byte(b : Byte) -> V128 {
  @simd.i8x16_splat(b)
}

///|
/// Loads 16 bytes from `buf` starting at `offset` into a `V128` vector.
/// Caller must ensure `offset >= 0 && offset + 16 <= buf.length()`.
#inline
pub fn load_fixed16(buf : FixedArray[Byte], offset : Int32) -> V128 {
  @simd.v128_load(buf, offset)
}

///|
/// Loads 16 bytes directly from a `BytesView` starting at `offset` without copying.
/// Caller must ensure `offset >= 0 && offset + 16 <= bs.length()`.
#inline
pub fn load_bytes_view16(bs : BytesView, offset : Int32) -> V128 {
  bs.unsafe_extract_v128_aligned(offset)
}

///|
/// Bitwise OR of two 16-byte `V128` vectors.
#inline
pub fn v128_or(a : V128, b : V128) -> V128 {
  @simd.v128_or_(a, b)
}

///|
/// Lane-wise equality comparison (`0xFF` where equal, `0x00` otherwise).
#inline
pub fn match_eq(v : V128, needle : V128) -> V128 {
  @simd.i8x16_eq(v, needle)
}

///|
/// Returns a 16-bit mask of lanes in `v` equal to `needle`.
#inline
pub fn match_eq_mask(v : V128, needle : V128) -> UInt32 {
  @simd.i8x16_bitmask(@simd.i8x16_eq(v, needle)).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask of lanes where `v1 == n1 && v2 == n2` using a single
/// `i8x16_bitmask` instruction.
#inline
pub fn match_both_eq_mask(v1 : V128, n1 : V128, v2 : V128, n2 : V128) -> UInt32 {
  let m = @simd.v128_and_(@simd.i8x16_eq(v1, n1), @simd.i8x16_eq(v2, n2))
  @simd.i8x16_bitmask(m).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask of lanes in `v` equal to either `n1` or `n2`.
#inline
pub fn match_eq2_mask(v : V128, n1 : V128, n2 : V128) -> UInt32 {
  let m = @simd.v128_or_(@simd.i8x16_eq(v, n1), @simd.i8x16_eq(v, n2))
  @simd.i8x16_bitmask(m).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask of lanes in `v` equal to `n1`, `n2`, or `n3`.
#inline
pub fn match_eq3_mask(v : V128, n1 : V128, n2 : V128, n3 : V128) -> UInt32 {
  let m = @simd.v128_or_(
    @simd.v128_or_(@simd.i8x16_eq(v, n1), @simd.i8x16_eq(v, n2)),
    @simd.i8x16_eq(v, n3),
  )
  @simd.i8x16_bitmask(m).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask of lanes in `v` equal to any of `n0`, `n1`, `n2`, or
/// `n3` using baseline SSE2 / Wasm-SIMD instructions (no `swizzle`).
#inline
pub fn match_eq4_mask(
  v : V128,
  n0 : V128,
  n1 : V128,
  n2 : V128,
  n3 : V128,
) -> UInt32 {
  let m01 = @simd.v128_or_(@simd.i8x16_eq(v, n0), @simd.i8x16_eq(v, n1))
  let m23 = @simd.v128_or_(@simd.i8x16_eq(v, n2), @simd.i8x16_eq(v, n3))
  @simd.i8x16_bitmask(@simd.v128_or_(m01, m23)).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask of lanes whose unsigned byte falls in `[lo, hi]`
/// (`hi - lo < 255`) using baseline SSE2 / Wasm-SIMD instructions:
/// `((v - lo) ^ 0x80) <_s ((hi - lo + 1) ^ 0x80)`.
#inline
pub fn match_range_mask(
  v : V128,
  lo_splat : V128,
  limit_signed_splat : V128,
) -> UInt32 {
  let shifted = @simd.v128_xor(
    @simd.i8x16_sub(v, lo_splat),
    @simd.i8x16_splat(b'\x80'),
  )
  @simd.i8x16_bitmask(@simd.i8x16_lt_s(shifted, limit_signed_splat)).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask containing the most-significant bit of each byte lane.
#inline
pub fn high_bit_mask(v : V128) -> UInt32 {
  @simd.i8x16_bitmask(v).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask of lanes whose low/high nibble lookup bitmasks intersect
/// (`(lo_lut[b & 0x0F] & hi_lut[b >> 4]) != 0`).
#inline
pub fn match_nibble_lut_mask(v : V128, lo_lut : V128, hi_lut : V128) -> UInt32 {
  let lo_nib = @simd.v128_and_(v, @simd.i8x16_splat(b'\x0F'))
  let hi_nib = @simd.i8x16_shr_u(v, 4)
  let hit = @simd.v128_and_(
    @simd.i8x16_swizzle(lo_lut, lo_nib),
    @simd.i8x16_swizzle(hi_lut, hi_nib),
  )
  @simd.i8x16_bitmask(@simd.i8x16_ne(hit, @simd.i8x16_splat(b'\x00'))).reinterpret_as_uint()
}
