// ── Unboxed Int32 Hashing ─────────────────────────────────────────────

///|
fn hash_int32(key : Int32) -> UInt32 {
  // Direct 32-bit Murmur3 finalizer (fmix32): zero Hash trait dispatch,
  // zero Option boxing, native 32-bit ops on wasm, wasm-gc, js, and native.
  let mut h = key.reinterpret_as_uint()
  h = (h ^ (h >> 16)) * 0x85EBCA6BU
  h = (h ^ (h >> 13)) * 0xC2B2AE35U
  h ^ (h >> 16)
}

// ── Types & Construction ──────────────────────────────────────────────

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
///   m.update(42, prev => prev.unwrap_or("") + "!")
///   debug_inspect(m.get(42), content="Some(\"answer!\")")
/// }
/// ```
pub struct IntMap[V] {
  priv mut ctrl : FixedArray[Byte]
  priv mut keys_buf : FixedArray[Int32]
  priv mut vals_buf : FixedArray[V?]
  priv mut cap : Int32
  priv mut len : Int32
  priv mut growth_left : Int32
}

///|
fn[V] IntMap::empty(capacity~ : Int32 = 0) -> IntMap[V] {
  let cap = next_pow2_cap(capacity)
  if cap == 0 {
    IntMap::{
      ctrl: FixedArray::make(0, CTRL_EMPTY),
      keys_buf: FixedArray::make(0, 0),
      vals_buf: FixedArray::make(0, None),
      cap: 0,
      len: 0,
      growth_left: 0,
    }
  } else {
    IntMap::{
      ctrl: FixedArray::make(cap + GROUP_WIDTH, CTRL_EMPTY),
      keys_buf: FixedArray::make(cap, 0),
      vals_buf: FixedArray::make(cap, None),
      cap,
      len: 0,
      growth_left: max_load_for(cap),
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
  let target = if entries.length() > capacity {
    entries.length()
  } else {
    capacity
  }
  let map : IntMap[V] = IntMap::empty(capacity=target)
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

// ── Inspection & Capacity ─────────────────────────────────────────────

///|
/// Returns the number of entries stored in this map in `O(1)` time.
pub fn[V] IntMap::length(self : IntMap[V]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the map contains no entries.
pub fn[V] IntMap::is_empty(self : IntMap[V]) -> Bool {
  self.len == 0
}

///|
/// Returns the number of allocated bucket slots (`0` or a power of two `>= 16`).
pub fn[V] IntMap::capacity(self : IntMap[V]) -> Int32 {
  self.cap
}

// ── Internal SwissTable Probing & Rehashing ───────────────────────────

///|
fn[V] IntMap::set_ctrl(self : IntMap[V], idx : Int32, tag : Byte) -> Unit {
  self.ctrl.unsafe_set(idx, tag)
  if idx < GROUP_WIDTH {
    self.ctrl.unsafe_set(self.cap + idx, tag)
  }
}

///|
fn[V] IntMap::find_slot(self : IntMap[V], key : Int32, h : UInt32) -> Int32 {
  guard self.len > 0 else { -1 }
  let mask = self.cap - 1
  let tag = h2_tag(h)
  for pos = h1_index(h, mask), stride = 0 {
    let mut matches = probe_match_tag(self.ctrl, pos, tag)
    while matches != 0U {
      let lane = matches.ctz()
      let idx = (pos + lane) & mask
      if self.keys_buf.unsafe_get(idx) == key {
        return idx
      }
      matches = matches & (matches - 1U)
    }
    if probe_match_empty(self.ctrl, pos) != 0U {
      return -1
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
fn[V] IntMap::find_insert_slot(self : IntMap[V], h : UInt32) -> Int32 {
  let mask = self.cap - 1
  for pos = h1_index(h, mask), stride = 0 {
    let avail = probe_match_empty_or_deleted(self.ctrl, pos)
    if avail != 0U {
      return (pos + avail.ctz()) & mask
    }
    let next_stride = stride + GROUP_WIDTH
    continue (pos + next_stride) & mask, next_stride
  }
}

///|
fn[V] IntMap::rehash(self : IntMap[V], new_cap : Int32) -> Unit {
  let old_ctrl = self.ctrl
  let old_keys = self.keys_buf
  let old_vals = self.vals_buf
  let old_cap = self.cap
  self.ctrl = FixedArray::make(new_cap + GROUP_WIDTH, CTRL_EMPTY)
  self.keys_buf = FixedArray::make(new_cap, 0)
  self.vals_buf = FixedArray::make(new_cap, None)
  self.cap = new_cap
  self.growth_left = max_load_for(new_cap) - self.len
  for i in 0..<old_cap {
    if (old_ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = old_keys.unsafe_get(i)
      let h = hash_int32(k)
      let dst = self.find_insert_slot(h)
      self.set_ctrl(dst, h2_tag(h))
      self.keys_buf.unsafe_set(dst, k)
      self.vals_buf.unsafe_set(dst, old_vals.unsafe_get(i))
    }
  }
}

///|
fn[V] IntMap::ensure_space_for_insert(self : IntMap[V]) -> Unit {
  if self.cap == 0 {
    self.rehash(16)
  } else if self.growth_left == 0 {
    if self.len < max_load_for(self.cap) / 2 {
      self.rehash(self.cap)
    } else {
      self.rehash(self.cap << 1)
    }
  }
}

///|
fn[V] IntMap::erase_slot(self : IntMap[V], idx : Int32) -> Unit {
  let mask = self.cap - 1
  let before = probe_match_empty(self.ctrl, (idx - GROUP_WIDTH) & mask)
  let after = probe_match_empty(self.ctrl, idx)
  let can_set_empty = before != 0U &&
    after != 0U &&
    before.clz() - 16 + after.ctz() < GROUP_WIDTH
  if can_set_empty {
    self.set_ctrl(idx, CTRL_EMPTY)
    self.growth_left += 1
  } else {
    self.set_ctrl(idx, CTRL_DELETED)
  }
  self.vals_buf.unsafe_set(idx, None)
  self.len -= 1
}

///|
/// Ensures the table can hold at least `additional` more entries without
/// reallocating.
pub fn[V] IntMap::reserve(self : IntMap[V], additional : Int32) -> Unit {
  guard additional > 0 else { () }
  let required = self.len + additional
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
    self.vals_buf = FixedArray::make(0, None)
    self.cap = 0
    self.growth_left = 0
  }
  let target_cap = next_pow2_cap(self.len)
  if target_cap < self.cap {
    self.rehash(target_cap)
  }
}

// ── Lookup & Mutation ─────────────────────────────────────────────────

///|
/// Returns `true` if `key` exists in this map in expected `O(1)` time.
pub fn[V] IntMap::contains(self : IntMap[V], key : Int32) -> Bool {
  guard self.len > 0 else { false }
  self.find_slot(key, hash_int32(key)) >= 0
}

///|
/// Returns the value associated with `key` in expected `O(1)` time, or `None`
/// if absent.
pub fn[V] IntMap::get(self : IntMap[V], key : Int32) -> V? {
  guard self.len > 0 else { None }
  let idx = self.find_slot(key, hash_int32(key))
  if idx >= 0 {
    self.vals_buf.unsafe_get(idx)
  } else {
    None
  }
}

///|
/// Inserts or updates `key` with `value` in amortized `O(1)` time, returning
/// the previous value if `key` was already present.
pub fn[V] IntMap::set(self : IntMap[V], key : Int32, value : V) -> V? {
  let h = hash_int32(key)
  let existing = self.find_slot(key, h)
  if existing >= 0 {
    let prev = self.vals_buf.unsafe_get(existing)
    self.vals_buf.unsafe_set(existing, Some(value))
    return prev
  }
  self.ensure_space_for_insert()
  let idx = self.find_insert_slot(h)
  if self.ctrl.unsafe_get(idx) == CTRL_EMPTY {
    self.growth_left -= 1
  }
  self.set_ctrl(idx, h2_tag(h))
  self.keys_buf.unsafe_set(idx, key)
  self.vals_buf.unsafe_set(idx, Some(value))
  self.len += 1
  None
}

///|
/// Returns the existing value for `key`, or computes and inserts `init()` if
/// absent.
pub fn[V] IntMap::get_or_init(
  self : IntMap[V],
  key : Int32,
  init : () -> V raise?,
) -> V raise? {
  let h = hash_int32(key)
  let existing = self.find_slot(key, h)
  if existing >= 0 && self.vals_buf.unsafe_get(existing) is Some(v) {
    return v
  }
  let val = init()
  self.ensure_space_for_insert()
  let idx = self.find_insert_slot(h)
  if self.ctrl.unsafe_get(idx) == CTRL_EMPTY {
    self.growth_left -= 1
  }
  self.set_ctrl(idx, h2_tag(h))
  self.keys_buf.unsafe_set(idx, key)
  self.vals_buf.unsafe_set(idx, Some(val))
  self.len += 1
  val
}

///|
/// Atomically inspects, inserts, updates, or deletes `key` in a single hash
/// probe (inspired by OCaml Jane Street `Core` `Map.change`).
pub fn[V] IntMap::change(
  self : IntMap[V],
  key : Int32,
  f : (V?) -> V? raise?,
) -> Unit raise? {
  let h = hash_int32(key)
  let existing = self.find_slot(key, h)
  if existing >= 0 {
    match f(self.vals_buf.unsafe_get(existing)) {
      Some(val) => self.vals_buf.unsafe_set(existing, Some(val))
      None => self.erase_slot(existing)
    }
  } else if f(None) is Some(val) {
    self.ensure_space_for_insert()
    let idx = self.find_insert_slot(h)
    if self.ctrl.unsafe_get(idx) == CTRL_EMPTY {
      self.growth_left -= 1
    }
    self.set_ctrl(idx, h2_tag(h))
    self.keys_buf.unsafe_set(idx, key)
    self.vals_buf.unsafe_set(idx, Some(val))
    self.len += 1
  }
}

///|
/// Inserts or updates `key` in a single hash probe using `f(current_value)`
/// (inspired by OCaml Jane Street `Core` `Map.update`).
pub fn[V] IntMap::update(
  self : IntMap[V],
  key : Int32,
  f : (V?) -> V raise?,
) -> Unit raise? {
  self.change(key, prev => Some(f(prev)))
}

///|
/// Removes `key` from the map in expected `O(1)` time and returns its value, or
/// `None` if absent.
pub fn[V] IntMap::remove(self : IntMap[V], key : Int32) -> V? {
  guard self.len > 0 else { None }
  let idx = self.find_slot(key, hash_int32(key))
  guard idx >= 0 else { None }
  let prev = self.vals_buf.unsafe_get(idx)
  self.erase_slot(idx)
  prev
}

///|
/// Removes all entries in `O(capacity)` time while retaining allocated buckets.
pub fn[V] IntMap::clear(self : IntMap[V]) -> Unit {
  guard self.cap > 0 else { () }
  self.ctrl.fill(CTRL_EMPTY)
  self.vals_buf.fill(None)
  self.len = 0
  self.growth_left = max_load_for(self.cap)
}

///|
/// Removes every entry for which `pred(key, value)` returns `true` and appends
/// the removed `(key, value)` pairs into `dst`.
pub fn[V] IntMap::extract_if(
  self : IntMap[V],
  pred : (Int32, V) -> Bool raise?,
  dst : Array[(Int32, V)],
) -> Unit raise? {
  for i in 0..<self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 &&
      self.vals_buf.unsafe_get(i) is Some(v) {
      let k = self.keys_buf.unsafe_get(i)
      if pred(k, v) {
        dst.push((k, v))
        self.erase_slot(i)
      }
    }
  }
}

///|
/// Retains only entries for which `pred(key, value)` returns `true`.
pub fn[V] IntMap::retain(
  self : IntMap[V],
  pred : (Int32, V) -> Bool raise?,
) -> Unit raise? {
  for i in 0..<self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 &&
      self.vals_buf.unsafe_get(i) is Some(v) {
      let k = self.keys_buf.unsafe_get(i)
      if !pred(k, v) {
        self.erase_slot(i)
      }
    }
  }
}

// ── Iteration & Conversion ────────────────────────────────────────────

///|
/// Iterates over all `(key, value)` pairs in bucket order.
pub fn[V] IntMap::iter(self : IntMap[V]) -> Iter[(Int32, V)] {
  let mut i = 0
  Iter(
    fn() {
      while i < self.cap {
        let cur = i
        i += 1
        if (self.ctrl.unsafe_get(cur).to_int() & 0x80) == 0 &&
          self.vals_buf.unsafe_get(cur) is Some(v) {
          return Some((self.keys_buf.unsafe_get(cur), v))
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
          return self.vals_buf.unsafe_get(cur)
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
/// Appends all `(key, value)` pairs into `dst` without allocating an
/// intermediate array (Go-style caller-buffer reuse).
pub fn[V] IntMap::append_to(self : IntMap[V], dst : Array[(Int32, V)]) -> Unit {
  for k, v in self.iter2() {
    dst.push((k, v))
  }
}

///|
/// Collects all `(key, value)` pairs into a newly allocated `Array`.
pub fn[V] IntMap::to_array(self : IntMap[V]) -> Array[(Int32, V)] {
  let out : Array[(Int32, V)] = Array(capacity=self.len)
  self.append_to(out)
  out
}

// ── Trait Implementations ─────────────────────────────────────────────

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
