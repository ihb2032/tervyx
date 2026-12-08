// Fused H2-tagged scalar linear probing backend (`wasm-gc`, `js`).
//
// Without hardware 16-byte SIMD, constructing two 16-bit masks per group costs
// 32 byte loads even on an immediate hit or empty slot. On non-SIMD targets we
// probe linearly with the 7-bit H2 fingerprint byte:
// - immediate hit at home bucket: 1 ctrl byte load + 1 index load + 1 key eq
// - immediate miss at empty bucket: 1 ctrl byte load
// - collision filtering: H2 rejects 127/128 non-matching buckets without
//   touching `indices` or `keys_buf`
//
// SAFETY NOTE
// Callers ensure `bucket_cap > 0` (power of two >= 16) and
// `mask == bucket_cap - 1`, so `b & mask` is always in `0..<bucket_cap` and
// `ctrl` contains at least one `CTRL_EMPTY` byte (proved by `index_max_load`).

///|
#inline
fn[K, V] IndexMap::set_ctrl(
  self : IndexMap[K, V],
  bucket : Int32,
  val : Byte,
) -> Unit {
  self.ctrl.unsafe_set(bucket, val)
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
  let ctrl = self.ctrl
  let indices = self.indices
  let keys = self.keys_buf
  for b = h1_index(h, mask) {
    let c = ctrl.unsafe_get(b)
    if c == tag {
      let di = indices.unsafe_get(b)
      if keys.unsafe_get(di) == key {
        return b
      }
    } else if c == CTRL_EMPTY {
      return -1
    }
    continue (b + 1) & mask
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
  let ctrl = self.ctrl
  let indices = self.indices
  let keys = self.keys_buf
  let mut first_avail = -1
  for b = h1_index(h, mask) {
    let c = ctrl.unsafe_get(b)
    if c == tag {
      let di = indices.unsafe_get(b)
      if keys.unsafe_get(di) == key {
        return b
      }
    } else if c == CTRL_EMPTY {
      let dst = if first_avail >= 0 { first_avail } else { b }
      return -(dst + 1)
    } else if c == CTRL_DELETED && first_avail < 0 {
      first_avail = b
    }
    continue (b + 1) & mask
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
  let ctrl = self.ctrl
  for b = h1_index(h, mask) {
    if (ctrl.unsafe_get(b).to_int() & 0x80) != 0 {
      return b
    }
    continue (b + 1) & mask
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
  let ctrl = self.ctrl
  let indices = self.indices
  for b = h1_index(h, mask) {
    if ctrl.unsafe_get(b) == tag && indices.unsafe_get(b) == dense_idx {
      return b
    }
    continue (b + 1) & mask
  }
}

///|
/// Returns `true` if `bucket` can be erased directly to `CTRL_EMPTY` (valid
/// whenever the immediately following bucket is `CTRL_EMPTY`).
#inline
fn[K, V] IndexMap::can_erase_to_empty(
  self : IndexMap[K, V],
  bucket : Int32,
) -> Bool {
  self.ctrl.unsafe_get((bucket + 1) & self.mask) == CTRL_EMPTY
}
