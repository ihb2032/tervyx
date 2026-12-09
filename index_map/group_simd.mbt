// V128 SIMD SwissTable sparse-index probing backend (`wasm`, `native`).
//
// Combines a single-load home-slot fast path (resolving uncollided hits in
// 1 ctrl byte check without V128 setup) with 16-byte V128 SIMD group probing
// on collisions and lazy `CTRL_EMPTY` splatting.
//
// SAFETY NOTE
// Callers ensure `bucket_cap > 0` (power of two >= 16), `mask == bucket_cap - 1`,
// and `ctrl.length() == bucket_cap + GROUP_WIDTH`, so
// `@simd_probe.load_fixed16(ctrl, pos)` is always in bounds for every
// `pos = pos & mask < bucket_cap`. At least one `CTRL_EMPTY` byte exists in
// every table (proved by `index_max_load`), guaranteeing loop termination.

///|
#inline
fn[K, V] IndexMap::set_ctrl(
  self : IndexMap[K, V],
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
/// Returns the sparse bucket index holding `key`, or `-1` if absent.
fn[K : Eq, V] IndexMap::find_bucket(
  self : IndexMap[K, V],
  key : K,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let pos0 = h1_index(h, mask)
  let ctrl = self.ctrl
  let indices = self.indices
  let keys = self.keys_buf
  let c0 = ctrl.unsafe_get(pos0)
  if c0 == tag {
    let di0 = indices.unsafe_get(pos0)
    if keys.unsafe_get(di0) == key {
      return pos0
    }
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
      if keys.unsafe_get(di) == key {
        return b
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
/// Single-probe lookup-or-insert-bucket: returns `bucket >= 0` if `key` exists,
/// or `-(avail + 1) < 0` for the first `EMPTY`/`DELETED` bucket along the probe
/// sequence. Requires `self.bucket_cap > 0`.
fn[K : Eq, V] IndexMap::find_or_prepare_insert(
  self : IndexMap[K, V],
  key : K,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let pos0 = h1_index(h, mask)
  let ctrl = self.ctrl
  let indices = self.indices
  let keys = self.keys_buf
  let c0 = ctrl.unsafe_get(pos0)
  if c0 == tag {
    let di0 = indices.unsafe_get(pos0)
    if keys.unsafe_get(di0) == key {
      return pos0
    }
  }
  let v_tag = @simd_probe.splat_byte(tag)
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  let mut first_avail = -1
  for pos = pos0, stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let mut matches = @simd_probe.match_eq_mask(g, v_tag)
    while matches != 0U {
      let lane = matches.ctz()
      let b = (pos + lane) & mask
      let di = indices.unsafe_get(b)
      if keys.unsafe_get(di) == key {
        return b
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
/// Finds the first available (`EMPTY` or `DELETED`) sparse bucket for a key
/// known to be absent (used during rehash / rebuild).
fn[K, V] IndexMap::find_insert_bucket(
  self : IndexMap[K, V],
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let pos0 = h1_index(h, mask)
  let ctrl = self.ctrl
  if (ctrl.unsafe_get(pos0).to_int() & 0x80) != 0 {
    return pos0
  }
  for pos = pos0, stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let avail = @simd_probe.high_bit_mask(g)
    if avail != 0U {
      return (pos + avail.ctz()) & mask
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
/// Locates the sparse bucket pointing to known live dense slot `dense_idx`
/// using its cached hash `h` (zero `K::equal` calls).
fn[K, V] IndexMap::find_bucket_by_dense_idx(
  self : IndexMap[K, V],
  dense_idx : Int32,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let pos0 = h1_index(h, mask)
  let ctrl = self.ctrl
  let indices = self.indices
  if ctrl.unsafe_get(pos0) == tag && indices.unsafe_get(pos0) == dense_idx {
    return pos0
  }
  let v_tag = @simd_probe.splat_byte(tag)
  for pos = pos0, stride = 0 {
    let g = @simd_probe.load_fixed16(ctrl, pos)
    let mut matches = @simd_probe.match_eq_mask(g, v_tag)
    while matches != 0U {
      let lane = matches.ctz()
      let b = (pos + lane) & mask
      if indices.unsafe_get(b) == dense_idx {
        return b
      }
      matches = matches & (matches - 1U)
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
/// Returns `true` if `bucket` can be erased directly to `CTRL_EMPTY` instead of
/// `CTRL_DELETED` (Abseil two-window empty-slot rule).
fn[K, V] IndexMap::can_erase_to_empty(
  self : IndexMap[K, V],
  bucket : Int32,
) -> Bool {
  let mask = self.mask
  let ctrl = self.ctrl
  let v_empty = @simd_probe.splat_byte(CTRL_EMPTY)
  let before = @simd_probe.match_eq_mask(
    @simd_probe.load_fixed16(ctrl, (bucket - GROUP_WIDTH) & mask),
    v_empty,
  )
  if before == 0U {
    return false
  }
  let after = @simd_probe.match_eq_mask(
    @simd_probe.load_fixed16(ctrl, bucket),
    v_empty,
  )
  if after == 0U {
    return false
  }
  before.clz() - 16 + after.ctz() < GROUP_WIDTH
}
