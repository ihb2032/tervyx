///|
/// Broadcasts a single byte across all 16 lanes of a `V128` vector.
pub fn splat_byte(b : Byte) -> V128 {
  @simd.i8x16_splat(b)
}

///|
/// Loads 16 bytes from `buf` starting at `offset` into a `V128` vector.
/// Caller must ensure `offset >= 0 && offset + 16 <= buf.length()`.
pub fn load_fixed16(buf : FixedArray[Byte], offset : Int32) -> V128 {
  @simd.v128_load(buf, offset)
}

///|
/// Loads 16 bytes directly from a `BytesView` starting at `offset` without copying.
/// Caller must ensure `offset >= 0 && offset + 16 <= bs.length()`.
pub fn load_bytes_view16(bs : BytesView, offset : Int32) -> V128 {
  bs.unsafe_extract_v128_aligned(offset)
}

///|
/// Returns a 16-bit mask of lanes in `v` equal to `needle`.
pub fn match_eq_mask(v : V128, needle : V128) -> UInt32 {
  @simd.i8x16_bitmask(@simd.i8x16_eq(v, needle)).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask of lanes in `v` equal to either `n1` or `n2`.
pub fn match_eq2_mask(v : V128, n1 : V128, n2 : V128) -> UInt32 {
  let m = @simd.v128_or_(@simd.i8x16_eq(v, n1), @simd.i8x16_eq(v, n2))
  @simd.i8x16_bitmask(m).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask of lanes in `v` equal to `n1`, `n2`, or `n3`.
pub fn match_eq3_mask(v : V128, n1 : V128, n2 : V128, n3 : V128) -> UInt32 {
  let m = @simd.v128_or_(
    @simd.v128_or_(@simd.i8x16_eq(v, n1), @simd.i8x16_eq(v, n2)),
    @simd.i8x16_eq(v, n3),
  )
  @simd.i8x16_bitmask(m).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask containing the most-significant bit of each byte lane.
pub fn high_bit_mask(v : V128) -> UInt32 {
  @simd.i8x16_bitmask(v).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask of lanes whose low/high nibble lookup bitmasks intersect
/// (`(lo_lut[b & 0x0F] & hi_lut[b >> 4]) != 0`).
pub fn match_nibble_lut_mask(v : V128, lo_lut : V128, hi_lut : V128) -> UInt32 {
  let lo_nib = @simd.v128_and_(v, @simd.i8x16_splat(b'\x0F'))
  let hi_nib = @simd.i8x16_shr_u(v, 4)
  let hit = @simd.v128_and_(
    @simd.i8x16_swizzle(lo_lut, lo_nib),
    @simd.i8x16_swizzle(hi_lut, hi_nib),
  )
  @simd.i8x16_bitmask(@simd.i8x16_ne(hit, @simd.i8x16_splat(b'\x00'))).reinterpret_as_uint()
}
