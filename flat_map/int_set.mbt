// SAFETY NOTE
// `IntSet` shares the SwissTable layout invariants of `IntMap` without a value
// array: when `cap > 0`, `cap` is a power of two >= 16, `mask == cap - 1`,
// `ctrl.length() == cap + GROUP_WIDTH`, and `keys_buf.length() == cap`.
// Occupied slots satisfy `(ctrl[i] & 0x80) == 0`.

///|
#inline
fn hash_int_set_key(key : Int32) -> UInt32 {
  // Single-multiply Murmur3 finalizer step: avoids strided-key clustering
  // (e.g. `i * 17`, `i * 1024`) while staying in 1 32-bit multiply across
  // wasm, wasm-gc, js, and native.
  let x = key.reinterpret_as_uint()
  let m = (x ^ (x >> 16)) * 0x85EBCA6BU
  m ^ (m >> 13)
}

///|
/// Primitive-specialized SwissTable hash set for unboxed `Int32` elements,
/// inspired by Java Agrona / `fastutil` specialized sets combined with Abseil
/// SwissTable 16-byte control-group probing.
///
/// Stores elements directly in `FixedArray[Int32]` without `Option` wrapping or
/// a value buffer (`5` bytes/slot), and hashes/compares keys natively without
/// generic `Hash` or `Eq` trait dispatch. Every `Int32` value including `0` and
/// `Int32::min_value` is a valid element.
///
/// # Example
/// ```mbt check
/// test {
///   let s = @flat_map.IntSet([1, 2, 3, 2])
///   assert_eq(s.length(), 3)
///   assert_true(s.contains(2))
///   assert_false(s.insert(2))
///   assert_true(s.remove(2))
///   assert_false(s.contains(2))
/// }
/// ```
pub struct IntSet {
  priv mut ctrl : FixedArray[Byte]
  priv mut keys_buf : FixedArray[Int32]
  priv mut cap : Int32
  priv mut mask : Int32
  priv mut len : Int32
  priv mut growth_left : Int32
  priv mut ver : Int32
}

///|
fn IntSet::empty(capacity~ : Int32 = 0) -> IntSet {
  let cap = next_pow2_cap(capacity)
  if cap == 0 {
    {
      ctrl: FixedArray::make(0, CTRL_EMPTY),
      keys_buf: FixedArray::make(0, 0),
      cap: 0,
      mask: 0,
      len: 0,
      growth_left: 0,
      ver: 0,
    }
  } else {
    {
      ctrl: FixedArray::make(cap + GROUP_WIDTH, CTRL_EMPTY),
      keys_buf: FixedArray::make(cap, 0),
      cap,
      mask: cap - 1,
      len: 0,
      growth_left: max_load_for(cap),
      ver: 0,
    }
  }
}

///|
/// Creates an `IntSet` populated from `values`, optionally pre-allocating
/// bucket capacity for at least `capacity` elements without reallocating.
#alias(from_array)
pub fn IntSet::IntSet(
  values : ArrayView[Int32],
  capacity~ : Int32 = 0,
) -> IntSet {
  let set = IntSet::empty(capacity=max_cap(values.length(), capacity))
  for x in values {
    ignore(set.insert(x))
  }
  set
}

///|
/// Creates an `IntSet` by collecting elements from `iter`.
pub fn IntSet::from_iter(iter : Iter[Int32]) -> IntSet {
  let set = IntSet::empty()
  for x in iter {
    ignore(set.insert(x))
  }
  set
}

///|
/// Returns the number of elements in the set in `O(1)` time.
#inline
pub fn IntSet::length(self : IntSet) -> Int32 {
  self.len
}

///|
/// Returns `true` if the set contains no elements.
#inline
pub fn IntSet::is_empty(self : IntSet) -> Bool {
  self.len == 0
}

///|
/// Returns the number of allocated bucket slots (`0` or a power of two `>= 16`).
#inline
pub fn IntSet::capacity(self : IntSet) -> Int32 {
  self.cap
}

///|
#inline
fn IntSet::set_ctrl(self : IntSet, idx : Int32, tag : Byte) -> Unit {
  self.ctrl.unsafe_set(idx, tag)
  if idx < GROUP_WIDTH {
    self.ctrl.unsafe_set(self.cap + idx, tag)
  }
}

///|
#inline(never)
fn IntSet::rehash(self : IntSet, new_cap : Int32) -> Unit {
  let old_ctrl = self.ctrl
  let old_keys = self.keys_buf
  let old_cap = self.cap
  self.ctrl = FixedArray::make(new_cap + GROUP_WIDTH, CTRL_EMPTY)
  self.keys_buf = FixedArray::make(new_cap, 0)
  self.cap = new_cap
  self.mask = new_cap - 1
  self.growth_left = max_load_for(new_cap) - self.len
  self.ver += 1
  for i in 0..<old_cap {
    if (old_ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = old_keys.unsafe_get(i)
      let h = hash_int_set_key(k)
      let dst = find_insert_slot_raw(self.ctrl, self.mask, h)
      self.set_ctrl(dst, h2_tag(h))
      self.keys_buf.unsafe_set(dst, k)
    }
  }
}

///|
#inline
fn IntSet::ensure_space_for_insert(self : IntSet) -> Unit {
  if self.cap == 0 {
    self.rehash(16)
  } else if self.growth_left == 0 {
    self.rehash(swiss_next_growth_cap(self.cap, self.len))
  }
}

///|
fn IntSet::erase_slot(self : IntSet, idx : Int32) -> Unit {
  if can_erase_to_empty(self.ctrl, idx, self.mask) {
    self.set_ctrl(idx, CTRL_EMPTY)
    self.growth_left += 1
  } else {
    self.set_ctrl(idx, CTRL_DELETED)
  }
  self.len -= 1
  self.ver += 1
}

///|
/// Ensures the set can hold at least `additional` more elements without
/// reallocating.
pub fn IntSet::reserve(self : IntSet, additional : Int32) -> Unit {
  guard additional > 0 else { () }
  let required = swiss_reserve_target(self.len, additional)
  let target_cap = next_pow2_cap(required)
  if target_cap > self.cap {
    self.rehash(target_cap)
  } else if required > self.len + self.growth_left {
    self.rehash(self.cap)
  }
}

///|
/// Shrinks backing storage to the smallest power-of-two capacity that fits
/// current elements (or `0` if empty).
pub fn IntSet::shrink_to_fit(self : IntSet) -> Unit {
  guard self.len > 0 else {
    self.ctrl = FixedArray::make(0, CTRL_EMPTY)
    self.keys_buf = FixedArray::make(0, 0)
    self.cap = 0
    self.mask = 0
    self.growth_left = 0
    self.ver += 1
  }
  let target_cap = next_pow2_cap(self.len)
  if target_cap < self.cap {
    self.rehash(target_cap)
  }
}

///|
/// Returns `true` if `key` is present in the set in expected `O(1)` time.
pub fn IntSet::contains(self : IntSet, key : Int32) -> Bool {
  guard self.len > 0 else { false }
  find_int_slot(self.ctrl, self.keys_buf, self.mask, key, hash_int_set_key(key)) >=
  0
}

///|
fn IntSet::insert_unique_hashed(self : IntSet, key : Int32, h : UInt32) -> Unit {
  if self.growth_left == 0 {
    self.ensure_space_for_insert()
  }
  let idx = find_insert_slot_raw(self.ctrl, self.mask, h)
  self.growth_left -= 1
  self.set_ctrl(idx, h2_tag(h))
  self.keys_buf.unsafe_set(idx, key)
  self.len += 1
  self.ver += 1
}

///|
fn IntSet::insert_prepared(
  self : IntSet,
  h : UInt32,
  prepared_idx : Int32,
  key : Int32,
) -> Unit {
  let idx = if self.growth_left == 0 {
    self.ensure_space_for_insert()
    find_insert_slot_raw(self.ctrl, self.mask, h)
  } else {
    prepared_idx
  }
  if self.ctrl.unsafe_get(idx) == CTRL_EMPTY {
    self.growth_left -= 1
  }
  self.set_ctrl(idx, h2_tag(h))
  self.keys_buf.unsafe_set(idx, key)
  self.len += 1
  self.ver += 1
}

///|
/// Inserts `key` into the set in amortized `O(1)` time. Returns `true` if `key`
/// was newly added, or `false` if already present.
pub fn IntSet::insert(self : IntSet, key : Int32) -> Bool {
  let h = hash_int_set_key(key)
  if self.cap == 0 {
    self.insert_prepared(h, 0, key)
    return true
  }
  let pos = find_or_prepare_int_insert(
    self.ctrl,
    self.keys_buf,
    self.mask,
    key,
    h,
  )
  if pos >= 0 {
    return false
  }
  self.insert_prepared(h, -(pos + 1), key)
  true
}

///|
/// Removes `key` from the set in expected `O(1)` time. Returns `true` if `key`
/// was present.
pub fn IntSet::remove(self : IntSet, key : Int32) -> Bool {
  guard self.len > 0 else { false }
  let idx = find_int_slot(
    self.ctrl,
    self.keys_buf,
    self.mask,
    key,
    hash_int_set_key(key),
  )
  guard idx >= 0 else { false }
  self.erase_slot(idx)
  true
}

///|
/// Removes all elements in `O(capacity)` time while retaining allocated
/// buckets.
pub fn IntSet::clear(self : IntSet) -> Unit {
  guard self.cap > 0 else { () }
  self.ctrl.fill(CTRL_EMPTY)
  self.len = 0
  self.growth_left = max_load_for(self.cap)
  self.ver += 1
}

///|
/// Removes every element for which `pred(key)` returns `true` and appends the
/// removed elements into `dst` (combining Rust `extract_if` with Go-style
/// caller-buffer reuse).
#locals(pred)
pub fn IntSet::extract_if(
  self : IntSet,
  pred : (Int32) -> Bool raise?,
  dst : Array[Int32],
) -> Unit raise? {
  let mut i = 0
  while i < self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = self.keys_buf.unsafe_get(i)
      let v0 = self.ver
      if pred(k) && self.ver == v0 {
        dst.push(k)
        self.erase_slot(i)
      }
    }
    i += 1
  }
}

///|
/// Retains only elements for which `pred(key)` returns `true`.
#locals(pred)
pub fn IntSet::retain(
  self : IntSet,
  pred : (Int32) -> Bool raise?,
) -> Unit raise? {
  let mut i = 0
  while i < self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = self.keys_buf.unsafe_get(i)
      let v0 = self.ver
      if !pred(k) && self.ver == v0 {
        self.erase_slot(i)
      }
    }
    i += 1
  }
}

///|
/// Returns a new `IntSet` containing all elements present in either `self` or
/// `other`.
pub fn IntSet::union(self : IntSet, other : IntSet) -> IntSet {
  let out = IntSet::empty(capacity=swiss_reserve_target(self.len, other.len))
  let c1 = self.ctrl
  let k1 = self.keys_buf
  for i in 0..<self.cap {
    if (c1.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = k1.unsafe_get(i)
      out.insert_unique_hashed(k, hash_int_set_key(k))
    }
  }
  let c2 = other.ctrl
  let k2 = other.keys_buf
  for i in 0..<other.cap {
    if (c2.unsafe_get(i).to_int() & 0x80) == 0 {
      ignore(out.insert(k2.unsafe_get(i)))
    }
  }
  out
}

///|
fn lazy_set_hint(n : Int32) -> Int32 {
  let half = n / 2
  if half > 512 {
    512
  } else if half < 16 {
    16
  } else {
    half
  }
}

///|
/// Returns a new `IntSet` containing elements present in both `self` and
/// `other`.
pub fn IntSet::intersection(self : IntSet, other : IntSet) -> IntSet {
  let (small, large) = if self.len <= other.len {
    (self, other)
  } else {
    (other, self)
  }
  let out = IntSet::empty()
  guard small.len > 0 && large.len > 0 else { out }
  let init_hint = lazy_set_hint(small.len)
  let ctrl = small.ctrl
  let keys = small.keys_buf
  for i in 0..<small.cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = keys.unsafe_get(i)
      let h = hash_int_set_key(k)
      if find_int_slot(large.ctrl, large.keys_buf, large.mask, k, h) >= 0 {
        if out.cap == 0 {
          out.rehash(next_pow2_cap(init_hint))
        }
        out.insert_unique_hashed(k, h)
      }
    }
  }
  out
}

///|
/// Returns a new `IntSet` containing elements in `self` that are not in
/// `other`.
pub fn IntSet::difference(self : IntSet, other : IntSet) -> IntSet {
  let out = IntSet::empty()
  guard self.len > 0 else { out }
  let init_hint = lazy_set_hint(self.len)
  let ctrl = self.ctrl
  let keys = self.keys_buf
  for i in 0..<self.cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = keys.unsafe_get(i)
      let h = hash_int_set_key(k)
      if other.len == 0 ||
        find_int_slot(other.ctrl, other.keys_buf, other.mask, k, h) < 0 {
        if out.cap == 0 {
          out.rehash(next_pow2_cap(init_hint))
        }
        out.insert_unique_hashed(k, h)
      }
    }
  }
  out
}

///|
/// Returns `true` if every element of `self` is also in `other`.
pub fn IntSet::is_subset(self : IntSet, other : IntSet) -> Bool {
  guard self.len <= other.len else { false }
  let ctrl = self.ctrl
  let keys = self.keys_buf
  for i in 0..<self.cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      guard other.contains(keys.unsafe_get(i)) else { return false }
    }
  }
  true
}

///|
/// Returns `true` if `self` and `other` share no common elements.
pub fn IntSet::is_disjoint(self : IntSet, other : IntSet) -> Bool {
  let (small, large) = if self.len <= other.len {
    (self, other)
  } else {
    (other, self)
  }
  let ctrl = small.ctrl
  let keys = small.keys_buf
  for i in 0..<small.cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      guard !large.contains(keys.unsafe_get(i)) else { return false }
    }
  }
  true
}

///|
/// Visits every element in bucket order.
#locals(f)
pub fn IntSet::each(self : IntSet, f : (Int32) -> Unit raise?) -> Unit raise? {
  let ctrl = self.ctrl
  let keys = self.keys_buf
  for i in 0..<self.cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      f(keys.unsafe_get(i))
    }
  }
}

///|
/// Iterates over all elements in bucket order.
pub fn IntSet::iter(self : IntSet) -> Iter[Int32] {
  let mut i = 0
  Iter(
    fn() {
      while i < self.cap {
        let cur = i
        i += 1
        if (self.ctrl.unsafe_get(cur).to_int() & 0x80) == 0 {
          return Some(self.keys_buf.unsafe_get(cur))
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
fn int_set_append_to(src : IntSet, dst : Array[Int32]) -> Unit {
  guard src.len > 0 else { return }
  dst.reserve_capacity(dst.length() + src.len)
  let ctrl = src.ctrl
  let keys = src.keys_buf
  for i in 0..<src.cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      dst.push(keys.unsafe_get(i))
    }
  }
}

///|
/// Appends all elements into `dst` without allocating an intermediate array
/// (Go-style caller-buffer reuse).
pub fn IntSet::append_to(self : IntSet, dst : Array[Int32]) -> Unit {
  int_set_append_to(self, dst)
}

///|
/// Drains all elements into `dst` and leaves `self` empty while preserving
/// allocated bucket capacity.
pub fn IntSet::drain_into(self : IntSet, dst : Array[Int32]) -> Unit {
  int_set_append_to(self, dst)
  self.clear()
}

///|
/// Collects all elements into a fresh `Array[Int32]`.
pub fn IntSet::to_array(self : IntSet) -> Array[Int32] {
  let out : Array[Int32] = Array(capacity=self.len)
  self.append_to(out)
  out
}

///|
pub impl Default for IntSet with fn default() {
  IntSet::empty()
}

///|
pub impl Eq for IntSet with fn equal(self, other) {
  guard self.len == other.len else { false }
  let ctrl = self.ctrl
  let keys = self.keys_buf
  for i in 0..<self.cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      guard other.contains(keys.unsafe_get(i)) else { return false }
    }
  }
  true
}

///|
pub impl @debug.Debug for IntSet with fn to_repr(self) {
  @debug.Repr::opaque_("IntSet", Repr(self.to_array()))
}
