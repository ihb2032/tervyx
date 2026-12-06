// ── V128 SIMD SwissTable Probing (`wasm` & `native`) ──────────────────

///|
fn[K : Eq, V] FlatHashMap::find_slot(
  self : FlatHashMap[K, V],
  key : K,
  h : UInt32,
) -> Int32 {
  guard self.len > 0 else { -1 }
  let mask = self.cap - 1
  let tag = h2_tag(h)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  for pos = h1_index(h, mask), stride = 0 {
    let packed = @simd_probe.match_byte_and_empty16(ctrl, pos, tag)
    let mut matches = packed & 0xFFFFU
    while matches != 0U {
      let lane = matches.ctz()
      let idx = (pos + lane) & mask
      if keys[idx] == key {
        return idx
      }
      matches = matches & (matches - 1U)
    }
    if (packed & 0xFFFF0000U) != 0U {
      return -1
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
fn[K, V] FlatHashMap::find_insert_slot(
  self : FlatHashMap[K, V],
  h : UInt32,
) -> Int32 {
  let mask = self.cap - 1
  let ctrl = self.ctrl
  for pos = h1_index(h, mask), stride = 0 {
    let avail = @simd_probe.match_empty_or_deleted16(ctrl, pos)
    if avail != 0U {
      return (pos + avail.ctz()) & mask
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
fn[V] IntMap::find_slot(self : IntMap[V], key : Int32, h : UInt32) -> Int32 {
  guard self.len > 0 else { -1 }
  let mask = self.cap - 1
  let tag = h2_tag(h)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  for pos = h1_index(h, mask), stride = 0 {
    let packed = @simd_probe.match_byte_and_empty16(ctrl, pos, tag)
    let mut matches = packed & 0xFFFFU
    while matches != 0U {
      let lane = matches.ctz()
      let idx = (pos + lane) & mask
      if keys.unsafe_get(idx) == key {
        return idx
      }
      matches = matches & (matches - 1U)
    }
    if (packed & 0xFFFF0000U) != 0U {
      return -1
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
fn[V] IntMap::find_insert_slot(self : IntMap[V], h : UInt32) -> Int32 {
  let mask = self.cap - 1
  let ctrl = self.ctrl
  for pos = h1_index(h, mask), stride = 0 {
    let avail = @simd_probe.match_empty_or_deleted16(ctrl, pos)
    if avail != 0U {
      return (pos + avail.ctz()) & mask
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
/// Abseil `was_never_full`: returns `true` if every 16-byte SIMD probe window
/// covering `idx` already contains at least one `CTRL_EMPTY` byte.
fn can_erase_to_empty(
  ctrl : FixedArray[Byte],
  idx : Int32,
  mask : Int32,
) -> Bool {
  let before = @simd_probe.match_empty16(ctrl, (idx - GROUP_WIDTH) & mask)
  let after = @simd_probe.match_empty16(ctrl, idx)
  before != 0U && after != 0U && before.clz() - 16 + after.ctz() < GROUP_WIDTH
}
