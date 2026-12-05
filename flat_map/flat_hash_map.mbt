///|
const GROUP_WIDTH : Int32 = 16

///|
const CTRL_EMPTY : Byte = b'\x80'

///|
const CTRL_DELETED : Byte = b'\xFE'

///|
fn max_load_for(cap : Int32) -> Int32 {
  // 7/8 (87.5%) max load factor matching Abseil SwissTable / Rust hashbrown.
  cap - (cap >> 3)
}

///|
fn next_pow2_cap(min_entries : Int32) -> Int32 {
  if min_entries <= 0 {
    return 0
  }
  // Smallest power-of-two capacity >= 16 whose 7/8 load accommodates min_entries.
  let mut cap = 16
  while max_load_for(cap) < min_entries {
    cap = cap << 1
  }
  cap
}

///|
fn[K : Hash] hash_key(key : K) -> UInt32 {
  // Pure 32-bit Murmur3 finalizer (fmix32): runs natively in 32-bit ints across
  // all four backends including JS (zero UInt64 emulation overhead).
  let mut h = key.hash().reinterpret_as_uint()
  h = (h ^ (h >> 16)) * 0x85EBCA6BU
  h = (h ^ (h >> 13)) * 0xC2B2AE35U
  h ^ (h >> 16)
}

///|
fn h2_tag(h : UInt32) -> Byte {
  (h & 0x7FU).to_byte()
}

///|
fn h1_index(h : UInt32, mask : Int32) -> Int32 {
  (h >> 7).reinterpret_as_int() & mask
}

///|
/// High-performance open-addressed SwissTable hash map using 16-byte control
/// metadata probing (`V128` SIMD on `wasm`/`native`, tight scalar on
/// `wasm-gc`/`js`) and flat Structure-of-Arrays (SoA) storage.
///
/// Inspired by Google Abseil `flat_hash_map`, Meta Folly `F14`, and Rust
/// `hashbrown::HashMap`.
pub struct FlatHashMap[K, V] {
  priv mut ctrl : FixedArray[Byte]
  priv mut keys_buf : FixedArray[K?]
  priv mut vals_buf : FixedArray[V?]
  priv mut cap : Int32
  priv mut len : Int32
  priv mut growth_left : Int32
}

///|
/// Creates an empty `FlatHashMap`, optionally pre-allocating capacity for at
/// least `capacity` entries without reallocating.
pub fn[K, V] FlatHashMap::new(capacity~ : Int32 = 0) -> FlatHashMap[K, V] {
  let cap = next_pow2_cap(capacity)
  if cap == 0 {
    FlatHashMap::{
      ctrl: FixedArray::make(0, CTRL_EMPTY),
      keys_buf: FixedArray::make(0, None),
      vals_buf: FixedArray::make(0, None),
      cap: 0,
      len: 0,
      growth_left: 0,
    }
  } else {
    FlatHashMap::{
      ctrl: FixedArray::make(cap + GROUP_WIDTH, CTRL_EMPTY),
      keys_buf: FixedArray::make(cap, None),
      vals_buf: FixedArray::make(cap, None),
      cap,
      len: 0,
      growth_left: max_load_for(cap),
    }
  }
}

///|
/// Creates a `FlatHashMap` from an array of `(key, value)` pairs.
/// Never retains a reference to the caller's array.
pub fn[K : Hash + Eq, V] FlatHashMap::from_array(
  entries : Array[(K, V)],
) -> FlatHashMap[K, V] {
  let copied = entries.copy()
  let map = FlatHashMap::new(capacity=copied.length())
  for pair in copied {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

///|
/// Creates a `FlatHashMap` by collecting `(key, value)` pairs from `iter`.
pub fn[K : Hash + Eq, V] FlatHashMap::from_iter(
  iter : Iter[(K, V)],
) -> FlatHashMap[K, V] {
  let map = FlatHashMap::new()
  for pair in iter {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

///|
/// Returns the number of entries stored in this map.
pub fn[K, V] FlatHashMap::length(self : FlatHashMap[K, V]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the map contains no entries.
pub fn[K, V] FlatHashMap::is_empty(self : FlatHashMap[K, V]) -> Bool {
  self.len == 0
}

///|
/// Returns the number of allocated bucket slots (0 or a power of two >= 16).
pub fn[K, V] FlatHashMap::capacity(self : FlatHashMap[K, V]) -> Int32 {
  self.cap
}

///|
fn[K, V] FlatHashMap::set_ctrl(
  self : FlatHashMap[K, V],
  idx : Int32,
  tag : Byte,
) -> Unit {
  self.ctrl.unsafe_set(idx, tag)
  if idx < GROUP_WIDTH {
    self.ctrl.unsafe_set(self.cap + idx, tag)
  }
}

///|
fn[K : Eq, V] FlatHashMap::find_slot(
  self : FlatHashMap[K, V],
  key : K,
  h : UInt32,
) -> Int32 {
  if self.len == 0 {
    return -1
  }
  let mask = self.cap - 1
  let tag = h2_tag(h)
  let mut pos = h1_index(h, mask)
  let mut stride = 0
  while true {
    let mut matches = probe_match_tag(self.ctrl, pos, tag)
    while matches != 0U {
      let lane = matches.ctz()
      let idx = (pos + lane) & mask
      if self.keys_buf.unsafe_get(idx) is Some(k) && k == key {
        return idx
      }
      matches = matches & (matches - 1U)
    }
    if probe_match_empty(self.ctrl, pos) != 0U {
      return -1
    }
    stride += GROUP_WIDTH
    pos = (pos + stride) & mask
  }
  -1
}

///|
fn[K, V] FlatHashMap::find_insert_slot(
  self : FlatHashMap[K, V],
  h : UInt32,
) -> Int32 {
  let mask = self.cap - 1
  let mut pos = h1_index(h, mask)
  let mut stride = 0
  while true {
    let avail = probe_match_empty_or_deleted(self.ctrl, pos)
    if avail != 0U {
      return (pos + avail.ctz()) & mask
    }
    stride += GROUP_WIDTH
    pos = (pos + stride) & mask
  }
  0
}

///|
fn[K : Hash, V] FlatHashMap::rehash(
  self : FlatHashMap[K, V],
  new_cap : Int32,
) -> Unit {
  let old_ctrl = self.ctrl
  let old_keys = self.keys_buf
  let old_vals = self.vals_buf
  let old_cap = self.cap
  self.ctrl = FixedArray::make(new_cap + GROUP_WIDTH, CTRL_EMPTY)
  self.keys_buf = FixedArray::make(new_cap, None)
  self.vals_buf = FixedArray::make(new_cap, None)
  self.cap = new_cap
  self.growth_left = max_load_for(new_cap) - self.len
  for i in 0..<old_cap {
    if (old_ctrl.unsafe_get(i).to_int() & 0x80) == 0 &&
      old_keys.unsafe_get(i) is Some(k) {
      let h = hash_key(k)
      let dst = self.find_insert_slot(h)
      self.set_ctrl(dst, h2_tag(h))
      self.keys_buf.unsafe_set(dst, Some(k))
      self.vals_buf.unsafe_set(dst, old_vals.unsafe_get(i))
    }
  }
}

///|
fn[K : Hash, V] FlatHashMap::ensure_space_for_insert(
  self : FlatHashMap[K, V],
) -> Unit {
  if self.cap == 0 {
    self.rehash(16)
  } else if self.growth_left == 0 {
    // Rehash in place when tombstones dominate; otherwise double capacity.
    if self.len < max_load_for(self.cap) / 2 {
      self.rehash(self.cap)
    } else {
      self.rehash(self.cap << 1)
    }
  }
}

///|
/// Ensures the table can hold at least `additional` more entries without
/// reallocating.
pub fn[K : Hash, V] FlatHashMap::reserve(
  self : FlatHashMap[K, V],
  additional : Int32,
) -> Unit {
  if additional <= 0 {
    return
  }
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
/// current entries (or 0 if empty).
pub fn[K : Hash, V] FlatHashMap::shrink_to_fit(
  self : FlatHashMap[K, V],
) -> Unit {
  if self.len == 0 {
    self.ctrl = FixedArray::make(0, CTRL_EMPTY)
    self.keys_buf = FixedArray::make(0, None)
    self.vals_buf = FixedArray::make(0, None)
    self.cap = 0
    self.growth_left = 0
    return
  }
  let target_cap = next_pow2_cap(self.len)
  if target_cap < self.cap {
    self.rehash(target_cap)
  }
}

///|
/// Returns `true` if `key` exists in this map.
pub fn[K : Hash + Eq, V] FlatHashMap::contains(
  self : FlatHashMap[K, V],
  key : K,
) -> Bool {
  if self.len == 0 {
    return false
  }
  self.find_slot(key, hash_key(key)) >= 0
}

///|
/// Returns the value associated with `key`, or `None` if absent.
pub fn[K : Hash + Eq, V] FlatHashMap::get(
  self : FlatHashMap[K, V],
  key : K,
) -> V? {
  if self.len == 0 {
    return None
  }
  let idx = self.find_slot(key, hash_key(key))
  if idx >= 0 {
    self.vals_buf.unsafe_get(idx)
  } else {
    None
  }
}

///|
/// Inserts or updates `key` with `value`, returning the previous value if
/// `key` was already present.
pub fn[K : Hash + Eq, V] FlatHashMap::set(
  self : FlatHashMap[K, V],
  key : K,
  value : V,
) -> V? {
  let h = hash_key(key)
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
  self.keys_buf.unsafe_set(idx, Some(key))
  self.vals_buf.unsafe_set(idx, Some(value))
  self.len += 1
  None
}

///|
/// Inserts `(key, value)` only if `key` is not already present.
/// Returns `true` if inserted, `false` if `key` already existed.
pub fn[K : Hash + Eq, V] FlatHashMap::insert_if_absent(
  self : FlatHashMap[K, V],
  key : K,
  value : V,
) -> Bool {
  let h = hash_key(key)
  if self.find_slot(key, h) >= 0 {
    return false
  }
  self.ensure_space_for_insert()
  let idx = self.find_insert_slot(h)
  if self.ctrl.unsafe_get(idx) == CTRL_EMPTY {
    self.growth_left -= 1
  }
  self.set_ctrl(idx, h2_tag(h))
  self.keys_buf.unsafe_set(idx, Some(key))
  self.vals_buf.unsafe_set(idx, Some(value))
  self.len += 1
  true
}

///|
/// Returns the existing value for `key`, or computes and inserts `init()` if absent.
pub fn[K : Hash + Eq, V] FlatHashMap::get_or_init(
  self : FlatHashMap[K, V],
  key : K,
  init : () -> V raise?,
) -> V raise? {
  let h = hash_key(key)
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
  self.keys_buf.unsafe_set(idx, Some(key))
  self.vals_buf.unsafe_set(idx, Some(val))
  self.len += 1
  val
}

///|
fn[K, V] FlatHashMap::erase_slot(self : FlatHashMap[K, V], idx : Int32) -> Unit {
  let mask = self.cap - 1
  let before = probe_match_empty(self.ctrl, (idx - GROUP_WIDTH) & mask)
  let after = probe_match_empty(self.ctrl, idx)
  // Abseil was_never_full optimization: write EMPTY directly if every 16-byte
  // probe window covering `idx` already contains an EMPTY byte.
  let can_set_empty = before != 0U &&
    after != 0U &&
    before.clz() - 16 + after.ctz() < GROUP_WIDTH
  if can_set_empty {
    self.set_ctrl(idx, CTRL_EMPTY)
    self.growth_left += 1
  } else {
    self.set_ctrl(idx, CTRL_DELETED)
  }
  self.keys_buf.unsafe_set(idx, None)
  self.vals_buf.unsafe_set(idx, None)
  self.len -= 1
}

///|
/// Removes `key` from the map and returns its value, or `None` if absent.
pub fn[K : Hash + Eq, V] FlatHashMap::remove(
  self : FlatHashMap[K, V],
  key : K,
) -> V? {
  if self.len == 0 {
    return None
  }
  let idx = self.find_slot(key, hash_key(key))
  if idx < 0 {
    return None
  }
  let prev = self.vals_buf.unsafe_get(idx)
  self.erase_slot(idx)
  prev
}

///|
/// Removes all entries while retaining allocated capacity.
pub fn[K, V] FlatHashMap::clear(self : FlatHashMap[K, V]) -> Unit {
  if self.cap == 0 {
    return
  }
  self.ctrl.fill(CTRL_EMPTY)
  self.keys_buf.fill(None)
  self.vals_buf.fill(None)
  self.len = 0
  self.growth_left = max_load_for(self.cap)
}

///|
/// Retains only entries for which `pred(key, value)` returns `true`.
pub fn[K, V] FlatHashMap::retain(
  self : FlatHashMap[K, V],
  pred : (K, V) -> Bool raise?,
) -> Unit raise? {
  for i in 0..<self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 &&
      self.keys_buf.unsafe_get(i) is Some(k) &&
      self.vals_buf.unsafe_get(i) is Some(v) {
      if !pred(k, v) {
        self.erase_slot(i)
      }
    }
  }
}

///|
/// Iterates over all `(key, value)` pairs in bucket order.
pub fn[K, V] FlatHashMap::iter2(self : FlatHashMap[K, V]) -> Iter2[K, V] {
  let mut i = 0
  Iter2(
    Iter(fn() {
      while i < self.cap {
        let cur = i
        i += 1
        if (self.ctrl.unsafe_get(cur).to_int() & 0x80) == 0 &&
          self.keys_buf.unsafe_get(cur) is Some(k) &&
          self.vals_buf.unsafe_get(cur) is Some(v) {
          return Some((k, v))
        }
      }
      None
    }),
  )
}

///|
/// Iterates over all keys in bucket order.
pub fn[K, V] FlatHashMap::keys(self : FlatHashMap[K, V]) -> Iter[K] {
  let mut i = 0
  Iter(fn() {
    while i < self.cap {
      let cur = i
      i += 1
      if (self.ctrl.unsafe_get(cur).to_int() & 0x80) == 0 {
        return self.keys_buf.unsafe_get(cur)
      }
    }
    None
  })
}

///|
/// Iterates over all values in bucket order.
pub fn[K, V] FlatHashMap::values(self : FlatHashMap[K, V]) -> Iter[V] {
  let mut i = 0
  Iter(fn() {
    while i < self.cap {
      let cur = i
      i += 1
      if (self.ctrl.unsafe_get(cur).to_int() & 0x80) == 0 {
        return self.vals_buf.unsafe_get(cur)
      }
    }
    None
  })
}

///|
/// Collects all `(key, value)` pairs into a newly allocated `Array`.
pub fn[K, V] FlatHashMap::to_array(self : FlatHashMap[K, V]) -> Array[(K, V)] {
  let out : Array[(K, V)] = Array(capacity=self.len)
  for k, v in self.iter2() {
    out.push((k, v))
  }
  out
}

///|
pub impl[K : Hash + Eq, V : Eq] Eq for FlatHashMap[K, V] with fn equal(
  self,
  other,
) {
  if self.len != other.len {
    return false
  }
  for k, v in self.iter2() {
    if other.get(k) != Some(v) {
      return false
    }
  }
  true
}
