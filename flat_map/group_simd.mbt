///|
fn probe_match_tag(
  ctrl : FixedArray[Byte],
  offset : Int32,
  tag : Byte,
) -> UInt32 {
  @simd_probe.match_byte16(ctrl, offset, tag)
}

///|
fn probe_match_empty(ctrl : FixedArray[Byte], offset : Int32) -> UInt32 {
  @simd_probe.match_empty16(ctrl, offset)
}

///|
fn probe_match_empty_or_deleted(
  ctrl : FixedArray[Byte],
  offset : Int32,
) -> UInt32 {
  @simd_probe.match_empty_or_deleted16(ctrl, offset)
}
