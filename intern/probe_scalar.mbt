// Append-only H2-tagged scalar linear probing backend (`wasm-gc`, `js`).
//
// Because interners never delete individual entries (zero `CTRL_DELETED`
// tombstones), linear probing terminates immediately at the first `CTRL_EMPTY`
// byte, resolving uncollided hits and misses in 1 ctrl byte load.
//
// SAFETY NOTE
// Callers ensure `bucket_cap >= 16` (power of two) and
// `mask == bucket_cap - 1`, with at least one `CTRL_EMPTY` byte guaranteed by
// `intern_max_load`.

///|
#inline
fn StringInterner::set_ctrl(
  self : StringInterner,
  bucket : Int32,
  val : Byte,
) -> Unit {
  self.ctrl.unsafe_set(bucket, val)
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
  let ctrl = self.ctrl
  let indices = self.indices
  let hashes = self.hashes
  let strings = self.strings
  for b = h1_index(h, mask) {
    let c = ctrl.unsafe_get(b)
    if c == tag {
      let di = indices.unsafe_get(b)
      if hashes.unsafe_get(di) == h && str_eq_view(strings.unsafe_get(di), view) {
        return di
      }
    } else if c == CTRL_EMPTY {
      return -1
    }
    continue (b + 1) & mask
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
  let ctrl = self.ctrl
  let indices = self.indices
  let hashes = self.hashes
  let strings = self.strings
  for b = h1_index(h, mask) {
    let c = ctrl.unsafe_get(b)
    if c == tag {
      let di = indices.unsafe_get(b)
      if hashes.unsafe_get(di) == h && str_eq_view(strings.unsafe_get(di), view) {
        return di
      }
    } else if c == CTRL_EMPTY {
      return -(b + 1)
    }
    continue (b + 1) & mask
  }
}

///|
/// Finds the first `CTRL_EMPTY` bucket for a key known to be absent (rehash).
fn StringInterner::find_empty_bucket(
  self : StringInterner,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let ctrl = self.ctrl
  for b = h1_index(h, mask) {
    if ctrl.unsafe_get(b) == CTRL_EMPTY {
      return b
    }
    continue (b + 1) & mask
  }
}

///|
#inline
fn BytesInterner::set_ctrl(
  self : BytesInterner,
  bucket : Int32,
  val : Byte,
) -> Unit {
  self.ctrl.unsafe_set(bucket, val)
}

///|
fn BytesInterner::find_dense_idx(
  self : BytesInterner,
  view : BytesView,
  h : UInt32,
) -> Int32 {
  let mask = self.mask
  let tag = h2_tag(h)
  let ctrl = self.ctrl
  let indices = self.indices
  let hashes = self.hashes
  let items = self.items
  for b = h1_index(h, mask) {
    let c = ctrl.unsafe_get(b)
    if c == tag {
      let di = indices.unsafe_get(b)
      if hashes.unsafe_get(di) == h && bytes_eq_view(items.unsafe_get(di), view) {
        return di
      }
    } else if c == CTRL_EMPTY {
      return -1
    }
    continue (b + 1) & mask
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
  let ctrl = self.ctrl
  let indices = self.indices
  let hashes = self.hashes
  let items = self.items
  for b = h1_index(h, mask) {
    let c = ctrl.unsafe_get(b)
    if c == tag {
      let di = indices.unsafe_get(b)
      if hashes.unsafe_get(di) == h && bytes_eq_view(items.unsafe_get(di), view) {
        return di
      }
    } else if c == CTRL_EMPTY {
      return -(b + 1)
    }
    continue (b + 1) & mask
  }
}

///|
fn BytesInterner::find_empty_bucket(self : BytesInterner, h : UInt32) -> Int32 {
  let mask = self.mask
  let ctrl = self.ctrl
  for b = h1_index(h, mask) {
    if ctrl.unsafe_get(b) == CTRL_EMPTY {
      return b
    }
    continue (b + 1) & mask
  }
}
