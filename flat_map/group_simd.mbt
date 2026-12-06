// ── V128 SIMD SwissTable Probing (`wasm` & `native`) ──────────────────

///|
fn[K : Eq, V] FlatHashMap::find_slot(
  self : FlatHashMap[K, V],
  key : K,
  h : UInt32,
) -> Int32 {
  guard self.len > 0 else { -1 }
  let mask = self.cap - 1
  let v_tag = @simd_probe.splat_byte(h2_tag(h))
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  for pos = h1_index(h, mask), stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let mut matches = @simd_probe.match_eq_mask(g, v_tag)
    while matches != 0U {
      let lane = matches.ctz()
      let idx = (pos + lane) & mask
      if keys[idx] == key {
        return idx
      }
      matches = matches & (matches - 1U)
    }
    if @simd_probe.match_eq_mask(g, v_empty) != 0U {
      return -1
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
/// Single-probe lookup-or-insert-slot (Abseil `find_or_prepare_insert` /
/// `hashbrown::find_or_find_insert_slot`): returns `idx >= 0` if `key` already
/// exists, or `-(avail + 1) < 0` for the first `EMPTY`/`DELETED` slot along
/// the probe sequence. Requires `self.cap > 0`.
fn[K : Eq, V] FlatHashMap::find_or_prepare_insert(
  self : FlatHashMap[K, V],
  key : K,
  h : UInt32,
) -> Int32 {
  let mask = self.cap - 1
  let v_tag = @simd_probe.splat_byte(h2_tag(h))
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  let mut first_avail = -1
  for pos = h1_index(h, mask), stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let mut matches = @simd_probe.match_eq_mask(g, v_tag)
    while matches != 0U {
      let lane = matches.ctz()
      let idx = (pos + lane) & mask
      if keys[idx] == key {
        return idx
      }
      matches = matches & (matches - 1U)
    }
    let avail = @simd_probe.high_bit_mask(g)
    if avail != 0U {
      if first_avail < 0 {
        first_avail = (pos + avail.ctz()) & mask
      }
      if @simd_probe.match_eq_mask(g, v_empty) != 0U {
        return -(first_avail + 1)
      }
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
  let v_tag = @simd_probe.splat_byte(h2_tag(h))
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  for pos = h1_index(h, mask), stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let mut matches = @simd_probe.match_eq_mask(g, v_tag)
    while matches != 0U {
      let lane = matches.ctz()
      let idx = (pos + lane) & mask
      if keys.unsafe_get(idx) == key {
        return idx
      }
      matches = matches & (matches - 1U)
    }
    if @simd_probe.match_eq_mask(g, v_empty) != 0U {
      return -1
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
fn[V] IntMap::find_or_prepare_insert(
  self : IntMap[V],
  key : Int32,
  h : UInt32,
) -> Int32 {
  let mask = self.cap - 1
  let v_tag = @simd_probe.splat_byte(h2_tag(h))
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  let mut first_avail = -1
  for pos = h1_index(h, mask), stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let mut matches = @simd_probe.match_eq_mask(g, v_tag)
    while matches != 0U {
      let lane = matches.ctz()
      let idx = (pos + lane) & mask
      if keys.unsafe_get(idx) == key {
        return idx
      }
      matches = matches & (matches - 1U)
    }
    let avail = @simd_probe.high_bit_mask(g)
    if avail != 0U {
      if first_avail < 0 {
        first_avail = (pos + avail.ctz()) & mask
      }
      if @simd_probe.match_eq_mask(g, v_empty) != 0U {
        return -(first_avail + 1)
      }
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
