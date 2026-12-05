///|
fn probe_match_tag(
  ctrl : FixedArray[Byte],
  offset : Int32,
  tag : Byte,
) -> UInt32 {
  let mut mask = 0U
  for i in 0..<16 {
    if ctrl.unsafe_get(offset + i) == tag {
      mask = mask | (1U << i)
    }
  }
  mask
}

///|
fn probe_match_empty(ctrl : FixedArray[Byte], offset : Int32) -> UInt32 {
  probe_match_tag(ctrl, offset, CTRL_EMPTY)
}

///|
fn probe_match_empty_or_deleted(
  ctrl : FixedArray[Byte],
  offset : Int32,
) -> UInt32 {
  let mut mask = 0U
  for i in 0..<16 {
    let b = ctrl.unsafe_get(offset + i)
    if b == CTRL_EMPTY || b == CTRL_DELETED {
      mask = mask | (1U << i)
    }
  }
  mask
}
