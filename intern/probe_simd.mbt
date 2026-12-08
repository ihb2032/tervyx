// Append-only V128 SIMD SwissTable probing backend (`wasm`, `native`).
//
// Because interners never delete individual entries (zero `CTRL_DELETED`
// tombstones), the 1-load home-bucket fast path resolves BOTH uncollided hits
// and uncollided empty-bucket misses in a single ctrl byte load without V128
// setup, falling back to 16-byte V128 group probing only on collisions.
//
// SAFETY NOTE
// Callers ensure `bucket_cap >= 16` (power of two), `mask == bucket_cap - 1`,
// and `ctrl.length() == bucket_cap + GROUP_WIDTH`. At least one `CTRL_EMPTY`
// byte exists in every table (proved by `intern_max_load`), guaranteeing loop
// termination.

///|
#inline
fn StringInterner::set_ctrl(
  self : StringInterner,
  bucket : Int32,
  val : Byte,
) -> Unit {
  let ctrl = self.ctrl
  ctrl.unsafe_set(bucket, val)
  if bucket < GROUP_WIDTH {
    ctrl.unsafe_set(bucket + self.bucket_cap, val)
  }
}

///|
/// Returns dense index `>= 0` if `view` is interned, or `-1` if absent.
fn StringInterner::find_dense_idx(
  self : StringInterner,
  view : StringView,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let pos0 = h1_index(h, mask)
  let ctrl = self.ctrl
  let indices = self.indices
  let hashes = self.hashes
  let strings = self.strings
  let c0 = ctrl.unsafe_get(pos0)
  if c0 == tag {
    let di0 = indices.unsafe_get(pos0)
    if hashes.unsafe_get(di0) == h && str_eq_view(strings.unsafe_get(di0), view) {
      return di0
    }
  } else if c0 == CTRL_EMPTY {
    return -1
  }
  let v_tag = @simd_probe.splat_byte(tag)
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  for pos = pos0, stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let mut matches = @simd_probe.match_eq_mask(g, v_tag)
    while matches != 0U {
      let lane = matches.ctz()
      let b = (pos + lane) & mask
      let di = indices.unsafe_get(b)
      if hashes.unsafe_get(di) == h && str_eq_view(strings.unsafe_get(di), view) {
        return di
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
/// Single-probe lookup-or-insert-bucket: returns dense index `>= 0` if `view`
/// already exists, or `-(empty_bucket + 1) < 0` for the first `CTRL_EMPTY`
/// bucket along the probe sequence. Requires `self.bucket_cap >= 16`.
fn StringInterner::find_or_prepare_insert(
  self : StringInterner,
  view : StringView,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let pos0 = h1_index(h, mask)
  let ctrl = self.ctrl
  let indices = self.indices
  let hashes = self.hashes
  let strings = self.strings
  let c0 = ctrl.unsafe_get(pos0)
  if c0 == tag {
    let di0 = indices.unsafe_get(pos0)
    if hashes.unsafe_get(di0) == h && str_eq_view(strings.unsafe_get(di0), view) {
      return di0
    }
  } else if c0 == CTRL_EMPTY {
    return -(pos0 + 1)
  }
  let v_tag = @simd_probe.splat_byte(tag)
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  for pos = pos0, stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let mut matches = @simd_probe.match_eq_mask(g, v_tag)
    while matches != 0U {
      let lane = matches.ctz()
      let b = (pos + lane) & mask
      let di = indices.unsafe_get(b)
      if hashes.unsafe_get(di) == h && str_eq_view(strings.unsafe_get(di), view) {
        return di
      }
      matches = matches & (matches - 1U)
    }
    let empties = @simd_probe.match_eq_mask(g, v_empty)
    if empties != 0U {
      let dst = (pos + empties.ctz()) & mask
      return -(dst + 1)
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
/// Finds the first `CTRL_EMPTY` bucket for a key known to be absent (rehash).
fn StringInterner::find_empty_bucket(
  self : StringInterner,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let pos0 = h1_index(h, mask)
  let ctrl = self.ctrl
  if ctrl.unsafe_get(pos0) == CTRL_EMPTY {
    return pos0
  }
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  for pos = pos0, stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let empties = @simd_probe.match_eq_mask(g, v_empty)
    if empties != 0U {
      return (pos + empties.ctz()) & mask
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
#inline
fn BytesInterner::set_ctrl(
  self : BytesInterner,
  bucket : Int32,
  val : Byte,
) -> Unit {
  let ctrl = self.ctrl
  ctrl.unsafe_set(bucket, val)
  if bucket < GROUP_WIDTH {
    ctrl.unsafe_set(bucket + self.bucket_cap, val)
  }
}

///|
fn BytesInterner::find_dense_idx(
  self : BytesInterner,
  view : BytesView,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let pos0 = h1_index(h, mask)
  let ctrl = self.ctrl
  let indices = self.indices
  let hashes = self.hashes
  let items = self.items
  let c0 = ctrl.unsafe_get(pos0)
  if c0 == tag {
    let di0 = indices.unsafe_get(pos0)
    if hashes.unsafe_get(di0) == h && bytes_eq_view(items.unsafe_get(di0), view) {
      return di0
    }
  } else if c0 == CTRL_EMPTY {
    return -1
  }
  let v_tag = @simd_probe.splat_byte(tag)
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  for pos = pos0, stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let mut matches = @simd_probe.match_eq_mask(g, v_tag)
    while matches != 0U {
      let lane = matches.ctz()
      let b = (pos + lane) & mask
      let di = indices.unsafe_get(b)
      if hashes.unsafe_get(di) == h && bytes_eq_view(items.unsafe_get(di), view) {
        return di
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
fn BytesInterner::find_or_prepare_insert(
  self : BytesInterner,
  view : BytesView,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let pos0 = h1_index(h, mask)
  let ctrl = self.ctrl
  let indices = self.indices
  let hashes = self.hashes
  let items = self.items
  let c0 = ctrl.unsafe_get(pos0)
  if c0 == tag {
    let di0 = indices.unsafe_get(pos0)
    if hashes.unsafe_get(di0) == h && bytes_eq_view(items.unsafe_get(di0), view) {
      return di0
    }
  } else if c0 == CTRL_EMPTY {
    return -(pos0 + 1)
  }
  let v_tag = @simd_probe.splat_byte(tag)
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  for pos = pos0, stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let mut matches = @simd_probe.match_eq_mask(g, v_tag)
    while matches != 0U {
      let lane = matches.ctz()
      let b = (pos + lane) & mask
      let di = indices.unsafe_get(b)
      if hashes.unsafe_get(di) == h && bytes_eq_view(items.unsafe_get(di), view) {
        return di
      }
      matches = matches & (matches - 1U)
    }
    let empties = @simd_probe.match_eq_mask(g, v_empty)
    if empties != 0U {
      let dst = (pos + empties.ctz()) & mask
      return -(dst + 1)
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
fn BytesInterner::find_empty_bucket(self : BytesInterner, h : UInt32) -> Int32 {
  let mask = self.mask
  let pos0 = h1_index(h, mask)
  let ctrl = self.ctrl
  if ctrl.unsafe_get(pos0) == CTRL_EMPTY {
    return pos0
  }
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  for pos = pos0, stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let empties = @simd_probe.match_eq_mask(g, v_empty)
    if empties != 0U {
      return (pos + empties.ctz()) & mask
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}
