// SAFETY NOTE for unchecked `V128` loads in this package.
//
// `match_empty16` and `match_empty_or_deleted16` load 16 contiguous bytes from
// `ctrl[offset .. offset + 16]` via `@simd.v128_load`. Callers in `flat_map`
// allocate `ctrl` with `cap + 16` mirrored bytes and mask `offset` into
// `0..<cap`, so every 16-byte window is strictly in bounds.

///|
const CTRL_EMPTY : Byte = b'\x80'

///|
const CTRL_SENTINEL : Byte = b'\xFF'

///|
/// Returns a 16-bit mask of `CTRL_EMPTY` lanes in `ctrl[offset .. offset + 16]`.
#inline
pub fn match_empty16(ctrl : FixedArray[Byte], offset : Int32) -> UInt32 {
  let group = @simd.v128_load(ctrl, offset)
  let empty = @simd.i8x16_splat(CTRL_EMPTY)
  @simd.i8x16_bitmask(@simd.i8x16_eq(group, empty)).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask of `CTRL_EMPTY` or `CTRL_DELETED` lanes in
/// `ctrl[offset .. offset + 16]`, excluding `CTRL_SENTINEL` and full
/// `0x00..0x7F` tags.
#inline
pub fn match_empty_or_deleted16(
  ctrl : FixedArray[Byte],
  offset : Int32,
) -> UInt32 {
  let group = @simd.v128_load(ctrl, offset)
  let sentinel = @simd.i8x16_splat(CTRL_SENTINEL)
  @simd.i8x16_bitmask(@simd.i8x16_lt_s(group, sentinel)).reinterpret_as_uint()
}
