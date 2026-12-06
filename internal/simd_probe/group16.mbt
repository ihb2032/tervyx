///|
/// Number of control bytes probed together in a single SIMD group.
pub const GROUP_WIDTH : Int32 = 16

///|
/// SwissTable control byte marking a never-used empty slot (`-128` as i8).
pub const CTRL_EMPTY : Byte = b'\x80'

///|
/// SwissTable control byte marking a deleted tombstone slot (`-2` as i8).
pub const CTRL_DELETED : Byte = b'\xFE'

///|
/// SwissTable control byte marking the end-of-table sentinel (`-1` as i8).
pub const CTRL_SENTINEL : Byte = b'\xFF'

///|
/// Returns a 16-bit mask of lanes in `ctrl[offset .. offset + 16]` equal to `tag`.
pub fn match_byte16(
  ctrl : FixedArray[Byte],
  offset : Int32,
  tag : Byte,
) -> UInt32 {
  let group = @simd.v128_load(ctrl, offset)
  let needle = @simd.i8x16_splat(tag)
  @simd.i8x16_bitmask(@simd.i8x16_eq(group, needle)).reinterpret_as_uint()
}

///|
/// Returns a packed 32-bit mask from a single 16-byte `V128` load of
/// `ctrl[offset .. offset + 16]`: low 16 bits match `tag`, high 16 bits match
/// `CTRL_EMPTY`.
pub fn match_byte_and_empty16(
  ctrl : FixedArray[Byte],
  offset : Int32,
  tag : Byte,
) -> UInt32 {
  let group = @simd.v128_load(ctrl, offset)
  let eq_tag = @simd.i8x16_bitmask(
    @simd.i8x16_eq(group, @simd.i8x16_splat(tag)),
  ).reinterpret_as_uint()
  let eq_empty = @simd.i8x16_bitmask(
    @simd.i8x16_eq(group, @simd.i8x16_splat(CTRL_EMPTY)),
  ).reinterpret_as_uint()
  eq_tag | (eq_empty << 16)
}

///|
/// Returns a 16-bit mask of `CTRL_EMPTY` lanes in `ctrl[offset .. offset + 16]`.
pub fn match_empty16(ctrl : FixedArray[Byte], offset : Int32) -> UInt32 {
  match_byte16(ctrl, offset, CTRL_EMPTY)
}

///|
/// Returns a 16-bit mask of `CTRL_EMPTY` or `CTRL_DELETED` lanes in
/// `ctrl[offset .. offset + 16]`, excluding `CTRL_SENTINEL` and full `0x00..0x7F` tags.
pub fn match_empty_or_deleted16(
  ctrl : FixedArray[Byte],
  offset : Int32,
) -> UInt32 {
  let group = @simd.v128_load(ctrl, offset)
  let sentinel = @simd.i8x16_splat(CTRL_SENTINEL)
  @simd.i8x16_bitmask(@simd.i8x16_lt_s(group, sentinel)).reinterpret_as_uint()
}

///|
/// Returns a 16-bit mask of full (`0x00..0x7F`) lanes in `ctrl[offset .. offset + 16]`.
pub fn match_full16(ctrl : FixedArray[Byte], offset : Int32) -> UInt32 {
  let group = @simd.v128_load(ctrl, offset)
  @simd.i8x16_bitmask(group).reinterpret_as_uint() ^ 0xFFFFU
}
