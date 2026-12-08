// Fused H2-tagged scalar linear probing backend (`wasm-gc`, `js`).
//
// Without hardware 16-byte SIMD, constructing two 16-bit masks per group costs
// 32 byte loads even on an immediate hit or empty slot. On non-SIMD targets we
// instead probe linearly with the 7-bit H2 fingerprint byte:
// - immediate hit at home slot: 1 ctrl byte load + 1 key compare
// - immediate miss at empty slot: 1 ctrl byte load
// - collision filtering: H2 rejects 127/128 non-matching keys without touching
//   `keys_buf`
// - `can_erase_to_empty` converts `idx` back to `CTRL_EMPTY` only when
//   `ctrl[(idx + 1) & mask] == CTRL_EMPTY`, preserving the invariant that no
//   `CTRL_EMPTY` appears between a live key's home slot and its position.
//
// SAFETY NOTE
// Callers ensure `cap > 0` (power of two >= 16) and `mask == cap - 1`, so
// `idx & mask` is always in `0..<cap` and `ctrl` contains at least one
// `CTRL_EMPTY` slot ensuring termination.

///|
fn[K : Eq, V] FlatHashMap::find_slot(
  self : FlatHashMap[K, V],
  key : K,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  for idx = h1_index(h, mask) {
    let c = ctrl.unsafe_get(idx)
    if c == tag {
      if keys[idx] == key {
        return idx
      }
    } else if c == CTRL_EMPTY {
      return -1
    }
    continue (idx + 1) & mask
  }
}

///|
fn[K : Eq, V] FlatHashMap::find_or_prepare_insert(
  self : FlatHashMap[K, V],
  key : K,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  let mut first_avail = -1
  for idx = h1_index(h, mask) {
    let c = ctrl.unsafe_get(idx)
    if c == tag {
      if keys[idx] == key {
        return idx
      }
    } else if c == CTRL_EMPTY {
      let dst = if first_avail >= 0 { first_avail } else { idx }
      return -(dst + 1)
    } else if c == CTRL_DELETED && first_avail < 0 {
      first_avail = idx
    }
    continue (idx + 1) & mask
  }
}

///|
fn[K, V] FlatHashMap::find_insert_slot(
  self : FlatHashMap[K, V],
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let ctrl = self.ctrl
  for idx = h1_index(h, mask) {
    if (ctrl.unsafe_get(idx).to_int() & 0x80) != 0 {
      return idx
    }
    continue (idx + 1) & mask
  }
}

///|
fn[V] IntMap::find_slot(self : IntMap[V], key : Int32, h : UInt32) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  for idx = h1_index(h, mask) {
    let c = ctrl.unsafe_get(idx)
    if c == tag {
      if keys.unsafe_get(idx) == key {
        return idx
      }
    } else if c == CTRL_EMPTY {
      return -1
    }
    continue (idx + 1) & mask
  }
}

///|
fn[V] IntMap::find_or_prepare_insert(
  self : IntMap[V],
  key : Int32,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  let mut first_avail = -1
  for idx = h1_index(h, mask) {
    let c = ctrl.unsafe_get(idx)
    if c == tag {
      if keys.unsafe_get(idx) == key {
        return idx
      }
    } else if c == CTRL_EMPTY {
      let dst = if first_avail >= 0 { first_avail } else { idx }
      return -(dst + 1)
    } else if c == CTRL_DELETED && first_avail < 0 {
      first_avail = idx
    }
    continue (idx + 1) & mask
  }
}

///|
fn[V] IntMap::find_insert_slot(self : IntMap[V], h : UInt32) -> Int32 {
  let mask = self.mask
  let ctrl = self.ctrl
  for idx = h1_index(h, mask) {
    if (ctrl.unsafe_get(idx).to_int() & 0x80) != 0 {
      return idx
    }
    continue (idx + 1) & mask
  }
}

///|
fn can_erase_to_empty(
  ctrl : FixedArray[Byte],
  idx : Int32,
  mask : Int32,
) -> Bool {
  ctrl.unsafe_get((idx + 1) & mask) == CTRL_EMPTY
}

///|
fn IntSet::find_slot(self : IntSet, key : Int32, h : UInt32) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  for idx = h1_index(h, mask) {
    let c = ctrl.unsafe_get(idx)
    if c == tag {
      if keys.unsafe_get(idx) == key {
        return idx
      }
    } else if c == CTRL_EMPTY {
      return -1
    }
    continue (idx + 1) & mask
  }
}

///|
fn IntSet::find_or_prepare_insert(
  self : IntSet,
  key : Int32,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  let mut first_avail = -1
  for idx = h1_index(h, mask) {
    let c = ctrl.unsafe_get(idx)
    if c == tag {
      if keys.unsafe_get(idx) == key {
        return idx
      }
    } else if c == CTRL_EMPTY {
      let dst = if first_avail >= 0 { first_avail } else { idx }
      return -(dst + 1)
    } else if c == CTRL_DELETED && first_avail < 0 {
      first_avail = idx
    }
    continue (idx + 1) & mask
  }
}

///|
fn IntSet::find_insert_slot(self : IntSet, h : UInt32) -> Int32 {
  let mask = self.mask
  let ctrl = self.ctrl
  for idx = h1_index(h, mask) {
    if (ctrl.unsafe_get(idx).to_int() & 0x80) != 0 {
      return idx
    }
    continue (idx + 1) & mask
  }
}
