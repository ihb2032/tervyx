// SAFETY NOTE
// Shares the same SwissTable layout invariants as `FlatHashMap`: when
// `cap > 0`, `cap` is a power of two >= 16, `mask == cap - 1`,
// `ctrl.length() == cap + GROUP_WIDTH`, and `keys_buf.length() == cap ==
// vals_buf.length()`. Occupied slots satisfy `(ctrl[i] & 0x80) == 0`.

///|
#inline
fn hash_int32(key : Int32) -> UInt32 {
  // Single-multiply 32-bit Fibonacci/bijection mixer: mixes all 32 input bits
  // into both H1 (upper bits) and H2 (low 7 bits) natively in 32-bit registers
  // across wasm, wasm-gc, js, and native.
  let h = key.reinterpret_as_uint()
  let m = (h ^ (h >> 16)) * 0x45D9F3BU
  m ^ (m >> 16)
}

///|
/// Primitive-specialized SwissTable hash map keyed by unboxed `Int32`, inspired
/// by Java Agrona / `fastutil` specialized maps combined with Abseil SwissTable
/// 16-byte control-group probing.
///
/// Stores keys directly in `FixedArray[Int32]` without `Option` wrapping (slot
/// occupancy is tracked by `ctrl`), and hashes/compares keys without generic
/// `Hash` or `Eq` trait dispatch. Every `Int32` value including `0` and
/// `Int32::min_value` is a valid key.
///
/// # Example
/// ```mbt check
/// test {
///   let m = @flat_map.IntMap([(0, "zero"), (42, "answer")])
///   debug_inspect(m.get(0), content="Some(\"zero\")")
///   m.change(42, prev => Some(prev.unwrap_or("") + "!"))
///   debug_inspect(m.get(42), content="Some(\"answer!\")")
/// }
/// ```
pub struct IntMap[V] {
  priv mut ctrl : FixedArray[Byte]
  priv mut keys_buf : FixedArray[Int32]
  priv mut vals_buf : UninitializedArray[V]
  priv mut cap : Int32
  priv mut mask : Int32
  priv mut len : Int32
  priv mut growth_left : Int32
  priv mut ver : Int32
}

///|
fn[V] IntMap::empty(capacity~ : Int32 = 0) -> IntMap[V] {
  let cap = next_pow2_cap(capacity)
  if cap == 0 {
    {
      ctrl: FixedArray::make(0, CTRL_EMPTY),
      keys_buf: FixedArray::make(0, 0),
      vals_buf: UninitializedArray::make(0),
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
      vals_buf: UninitializedArray::make(cap),
      cap,
      mask: cap - 1,
      len: 0,
      growth_left: max_load_for(cap),
      ver: 0,
    }
  }
}

///|
/// Creates an `IntMap` populated from `entries`, optionally pre-allocating
/// bucket capacity for at least `capacity` entries without reallocating.
///
/// Duplicate keys keep the last value in input order.
#alias(from_array)
pub fn[V] IntMap::IntMap(
  entries : ArrayView[(Int32, V)],
  capacity~ : Int32 = 0,
) -> IntMap[V] {
  let map : IntMap[V] = IntMap::empty(
    capacity=max_cap(entries.length(), capacity),
  )
  for pair in entries {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

///|
/// Creates an `IntMap` by collecting `(key, value)` pairs from `iter`.
pub fn[V] IntMap::from_iter(iter : Iter[(Int32, V)]) -> IntMap[V] {
  let map : IntMap[V] = IntMap::empty()
  for pair in iter {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

///|
/// Returns the number of entries stored in this map in `O(1)` time.
#inline
pub fn[V] IntMap::length(self : IntMap[V]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the map contains no entries.
#inline
pub fn[V] IntMap::is_empty(self : IntMap[V]) -> Bool {
  self.len == 0
}

///|
/// Returns the number of allocated bucket slots (`0` or a power of two `>= 16`).
#inline
pub fn[V] IntMap::capacity(self : IntMap[V]) -> Int32 {
  self.cap
}

///|
#inline
fn[V] IntMap::set_ctrl(self : IntMap[V], idx : Int32, tag : Byte) -> Unit {
  self.ctrl.unsafe_set(idx, tag)
  if idx < GROUP_WIDTH {
    self.ctrl.unsafe_set(self.cap + idx, tag)
  }
}

///|
#inline(never)
fn[V] IntMap::rehash(self : IntMap[V], new_cap : Int32) -> Unit {
  let old_ctrl = self.ctrl
  let old_keys = self.keys_buf
  let old_vals = self.vals_buf
  let old_cap = self.cap
  self.ctrl = FixedArray::make(new_cap + GROUP_WIDTH, CTRL_EMPTY)
  self.keys_buf = FixedArray::make(new_cap, 0)
  self.vals_buf = UninitializedArray::make(new_cap)
  self.cap = new_cap
  self.mask = new_cap - 1
  self.growth_left = max_load_for(new_cap) - self.len
  self.ver += 1
  for i in 0..<old_cap {
    if (old_ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = old_keys.unsafe_get(i)
      let h = hash_int32(k)
      let dst = find_insert_slot_raw(self.ctrl, self.mask, h)
      self.set_ctrl(dst, h2_tag(h))
      self.keys_buf.unsafe_set(dst, k)
      self.vals_buf[dst] = old_vals[i]
    }
  }
}

///|
#inline
fn[V] IntMap::ensure_space_for_insert(self : IntMap[V]) -> Unit {
  if self.cap == 0 {
    self.rehash(16)
  } else if self.growth_left == 0 {
    self.rehash(swiss_next_growth_cap(self.cap, self.len))
  }
}

///|
fn[V] IntMap::erase_slot(self : IntMap[V], idx : Int32) -> Unit {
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
/// Ensures the table can hold at least `additional` more entries without
/// reallocating.
pub fn[V] IntMap::reserve(self : IntMap[V], additional : Int32) -> Unit {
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
/// current entries (or `0` if empty).
pub fn[V] IntMap::shrink_to_fit(self : IntMap[V]) -> Unit {
  guard self.len > 0 else {
    self.ctrl = FixedArray::make(0, CTRL_EMPTY)
    self.keys_buf = FixedArray::make(0, 0)
    self.vals_buf = UninitializedArray::make(0)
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
/// Returns `true` if `key` exists in this map in expected `O(1)` time.
pub fn[V] IntMap::contains(self : IntMap[V], key : Int32) -> Bool {
  guard self.len > 0 else { false }
  find_int_slot(self.ctrl, self.keys_buf, self.mask, key, hash_int32(key)) >= 0
}

///|
/// Returns the value associated with `key` in expected `O(1)` time, or `None`
/// if absent.
pub fn[V] IntMap::get(self : IntMap[V], key : Int32) -> V? {
  guard self.len > 0 else { None }
  let idx = find_int_slot(
    self.ctrl,
    self.keys_buf,
    self.mask,
    key,
    hash_int32(key),
  )
  if idx >= 0 {
    Some(self.vals_buf[idx])
  } else {
    None
  }
}

///|
fn[V] IntMap::insert_prepared(
  self : IntMap[V],
  h : UInt32,
  prepared_idx : Int32,
  key : Int32,
  val : V,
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
  self.vals_buf[idx] = val
  self.len += 1
  self.ver += 1
}

///|
/// Inserts or updates `key` with `value` in amortized `O(1)` time, returning
/// the previous value if `key` was already present.
#owned(value)
pub fn[V] IntMap::set(self : IntMap[V], key : Int32, value : V) -> V? {
  let h = hash_int32(key)
  if self.cap == 0 {
    self.insert_prepared(h, 0, key, value)
    return None
  }
  let pos = find_or_prepare_int_insert(
    self.ctrl,
    self.keys_buf,
    self.mask,
    key,
    h,
  )
  if pos >= 0 {
    let prev = self.vals_buf[pos]
    self.vals_buf[pos] = value
    return Some(prev)
  }
  self.insert_prepared(h, -(pos + 1), key, value)
  None
}

///|
/// Returns the existing value for `key`, or computes and inserts `init()` if
/// absent.
#locals(init)
pub fn[V] IntMap::get_or_init(
  self : IntMap[V],
  key : Int32,
  init : () -> V raise?,
) -> V raise? {
  let h = hash_int32(key)
  let prepared = if self.cap == 0 {
    0
  } else {
    let pos = find_or_prepare_int_insert(
      self.ctrl,
      self.keys_buf,
      self.mask,
      key,
      h,
    )
    if pos >= 0 {
      return self.vals_buf[pos]
    }
    -(pos + 1)
  }
  let v0 = self.ver
  let val = init()
  if self.ver == v0 {
    self.insert_prepared(h, prepared, key, val)
  } else {
    ignore(self.set(key, val))
  }
  val
}

///|
/// Atomically inspects, inserts, updates, or deletes `key` in a single hash
/// probe (inspired by OCaml Jane Street `Core` `Map.change`).
#locals(f)
pub fn[V] IntMap::change(
  self : IntMap[V],
  key : Int32,
  f : (V?) -> V? raise?,
) -> Unit raise? {
  let h = hash_int32(key)
  let pos = if self.cap == 0 {
    -1
  } else {
    find_or_prepare_int_insert(self.ctrl, self.keys_buf, self.mask, key, h)
  }
  let v0 = self.ver
  if pos >= 0 {
    match f(Some(self.vals_buf[pos])) {
      Some(val) =>
        if self.ver == v0 {
          self.vals_buf[pos] = val
        } else {
          ignore(self.set(key, val))
        }
      None =>
        if self.ver == v0 {
          self.erase_slot(pos)
        } else {
          ignore(self.remove(key))
        }
    }
  } else if f(None) is Some(val) {
    if self.ver == v0 {
      self.insert_prepared(h, -(pos + 1), key, val)
    } else {
      ignore(self.set(key, val))
    }
  }
}

///|
/// Removes `key` from the map in expected `O(1)` time and returns its value, or
/// `None` if absent.
pub fn[V] IntMap::remove(self : IntMap[V], key : Int32) -> V? {
  guard self.len > 0 else { None }
  let idx = find_int_slot(
    self.ctrl,
    self.keys_buf,
    self.mask,
    key,
    hash_int32(key),
  )
  guard idx >= 0 else { None }
  let prev = self.vals_buf[idx]
  self.erase_slot(idx)
  Some(prev)
}

///|
/// Removes all entries in `O(capacity)` time while retaining allocated buckets.
pub fn[V] IntMap::clear(self : IntMap[V]) -> Unit {
  guard self.cap > 0 else { () }
  self.ctrl.fill(CTRL_EMPTY)
  self.vals_buf = UninitializedArray::make(self.cap)
  self.len = 0
  self.growth_left = max_load_for(self.cap)
  self.ver += 1
}

///|
/// Removes every entry for which `pred(key, value)` returns `true` and appends
/// the removed `(key, value)` pairs into `dst`.
#locals(pred)
pub fn[V] IntMap::extract_if(
  self : IntMap[V],
  pred : (Int32, V) -> Bool raise?,
  dst : Array[(Int32, V)],
) -> Unit raise? {
  let mut i = 0
  while i < self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = self.keys_buf.unsafe_get(i)
      let v = self.vals_buf[i]
      let v0 = self.ver
      if pred(k, v) && self.ver == v0 {
        dst.push((k, v))
        self.erase_slot(i)
      }
    }
    i += 1
  }
}

///|
/// Retains only entries for which `pred(key, value)` returns `true`.
#locals(pred)
pub fn[V] IntMap::retain(
  self : IntMap[V],
  pred : (Int32, V) -> Bool raise?,
) -> Unit raise? {
  let mut i = 0
  while i < self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = self.keys_buf.unsafe_get(i)
      let v = self.vals_buf[i]
      let v0 = self.ver
      if !pred(k, v) && self.ver == v0 {
        self.erase_slot(i)
      }
    }
    i += 1
  }
}

///|
/// Visits every `(key, value)` entry in bucket order without allocating an
/// iterator.
#locals(f)
pub fn[V] IntMap::each(
  self : IntMap[V],
  f : (Int32, V) -> Unit raise?,
) -> Unit raise? {
  let ctrl = self.ctrl
  let keys = self.keys_buf
  let vals = self.vals_buf
  let cap = self.cap
  for i in 0..<cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      f(keys.unsafe_get(i), vals[i])
    }
  }
}

///|
/// Iterates over all `(key, value)` pairs in bucket order.
pub fn[V] IntMap::iter(self : IntMap[V]) -> Iter[(Int32, V)] {
  let mut i = 0
  Iter(
    fn() {
      while i < self.cap {
        let cur = i
        i += 1
        if (self.ctrl.unsafe_get(cur).to_int() & 0x80) == 0 {
          return Some((self.keys_buf.unsafe_get(cur), self.vals_buf[cur]))
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
/// Iterates over all `(key, value)` pairs as a two-element iterator in bucket
/// order.
pub fn[V] IntMap::iter2(self : IntMap[V]) -> Iter2[Int32, V] {
  Iter2(self.iter())
}

///|
/// Iterates over all keys in bucket order.
pub fn[V] IntMap::keys(self : IntMap[V]) -> Iter[Int32] {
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
/// Iterates over all values in bucket order.
pub fn[V] IntMap::values(self : IntMap[V]) -> Iter[V] {
  let mut i = 0
  Iter(
    fn() {
      while i < self.cap {
        let cur = i
        i += 1
        if (self.ctrl.unsafe_get(cur).to_int() & 0x80) == 0 {
          return Some(self.vals_buf[cur])
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
fn[V] int_map_append_to(src : IntMap[V], dst : Array[(Int32, V)]) -> Unit {
  guard src.len > 0 else { return }
  dst.reserve_capacity(dst.length() + src.len)
  let ctrl = src.ctrl
  let keys = src.keys_buf
  let vals = src.vals_buf
  for i in 0..<src.cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      dst.push((keys.unsafe_get(i), vals[i]))
    }
  }
}

///|
/// Appends all `(key, value)` pairs into `dst` without allocating an
/// intermediate array (Go-style caller-buffer reuse).
pub fn[V] IntMap::append_to(self : IntMap[V], dst : Array[(Int32, V)]) -> Unit {
  int_map_append_to(self, dst)
}

///|
/// Moves all `(key, value)` pairs into `dst` and clears the map while
/// retaining allocated buckets.
pub fn[V] IntMap::drain_into(self : IntMap[V], dst : Array[(Int32, V)]) -> Unit {
  int_map_append_to(self, dst)
  self.clear()
}

///|
/// Collects all `(key, value)` pairs into a newly allocated `Array`.
pub fn[V] IntMap::to_array(self : IntMap[V]) -> Array[(Int32, V)] {
  let out : Array[(Int32, V)] = Array(capacity=self.len)
  self.append_to(out)
  out
}

///|
pub impl[V] Default for IntMap[V] with fn default() {
  IntMap::empty()
}

///|
pub impl[V : Eq] Eq for IntMap[V] with fn equal(self, other) {
  guard self.len == other.len else { false }
  for k, v in self.iter2() {
    guard other.get(k) == Some(v) else { return false }
  }
  true
}

///|
pub impl[V : @debug.Debug] @debug.Debug for IntMap[V] with fn to_repr(self) {
  @debug.Repr::opaque_(
    "IntMap",
    @debug.Repr::map([ for k, v in self.iter2() => (Repr(k), Repr(v)) ]),
  )
}
