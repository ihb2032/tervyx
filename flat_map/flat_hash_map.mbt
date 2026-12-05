// ── SwissTable Constants & Hashing Helpers ────────────────────────────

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
  guard min_entries > 0 else { 0 }
  // Smallest power-of-two capacity >= 16 whose 7/8 load accommodates min_entries.
  for cap = 16; max_load_for(cap) < min_entries; {
    continue cap << 1
  } nobreak {
    cap
  }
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

// ── Types & Construction ──────────────────────────────────────────────

///|
/// High-performance open-addressed SwissTable hash map using 16-byte control
/// metadata probing (`V128` SIMD on `wasm`/`native`, tight scalar on
/// `wasm-gc`/`js`) and flat Structure-of-Arrays (SoA) storage.
///
/// Inspired by Google Abseil `flat_hash_map`, Meta Folly `F14`, and Rust
/// `hashbrown::HashMap`.
///
/// # Example
/// ```mbt check
/// test {
///   let m = @flat_map.FlatHashMap([(1, "a"), (2, "b")])
///   debug_inspect(m.get(1), content="Some(\"a\")")
///   assert_eq(m.set(2, "B"), Some("b"))
///   assert_eq(m.length(), 2)
/// }
/// ```
pub struct FlatHashMap[K, V] {
  priv mut ctrl : FixedArray[Byte]
  priv mut keys_buf : FixedArray[K?]
  priv mut vals_buf : FixedArray[V?]
  priv mut cap : Int32
  priv mut len : Int32
  priv mut growth_left : Int32
}

///|
fn[K, V] FlatHashMap::empty(capacity~ : Int32 = 0) -> FlatHashMap[K, V] {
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
/// Creates a `FlatHashMap` populated from `entries`, optionally pre-allocating
/// bucket capacity for at least `capacity` entries without reallocating.
///
/// Duplicate keys keep the last value in input order.
#alias(from_array)
pub fn[K : Hash + Eq, V] FlatHashMap::FlatHashMap(
  entries : ArrayView[(K, V)],
  capacity~ : Int32 = 0,
) -> FlatHashMap[K, V] {
  let target = if entries.length() > capacity {
    entries.length()
  } else {
    capacity
  }
  let map : FlatHashMap[K, V] = FlatHashMap::empty(capacity=target)
  for pair in entries {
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
  let map : FlatHashMap[K, V] = FlatHashMap::empty()
  for pair in iter {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

// ── Inspection & Capacity ─────────────────────────────────────────────

///|
/// Returns the number of entries stored in this map in `O(1)` time.
pub fn[K, V] FlatHashMap::length(self : FlatHashMap[K, V]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the map contains no entries.
pub fn[K, V] FlatHashMap::is_empty(self : FlatHashMap[K, V]) -> Bool {
  self.len == 0
}

///|
/// Returns the number of allocated bucket slots (`0` or a power of two `>= 16`).
pub fn[K, V] FlatHashMap::capacity(self : FlatHashMap[K, V]) -> Int32 {
  self.cap
}

// ── Internal SwissTable Probing & Rehashing ───────────────────────────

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
  guard self.len > 0 else { -1 }
  let mask = self.cap - 1
  let tag = h2_tag(h)
  for pos = h1_index(h, mask), stride = 0 {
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
/// Ensures the table can hold at least `additional` more entries without
/// reallocating.
pub fn[K : Hash, V] FlatHashMap::reserve(
  self : FlatHashMap[K, V],
  additional : Int32,
) -> Unit {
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
pub fn[K : Hash, V] FlatHashMap::shrink_to_fit(
  self : FlatHashMap[K, V],
) -> Unit {
  guard self.len > 0 else {
    self.ctrl = FixedArray::make(0, CTRL_EMPTY)
    self.keys_buf = FixedArray::make(0, None)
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
pub fn[K : Hash + Eq, V] FlatHashMap::contains(
  self : FlatHashMap[K, V],
  key : K,
) -> Bool {
  guard self.len > 0 else { false }
  self.find_slot(key, hash_key(key)) >= 0
}

///|
/// Returns the value associated with `key` in expected `O(1)` time, or `None`
/// if absent.
pub fn[K : Hash + Eq, V] FlatHashMap::get(
  self : FlatHashMap[K, V],
  key : K,
) -> V? {
  guard self.len > 0 else { None }
  let idx = self.find_slot(key, hash_key(key))
  if idx >= 0 {
    self.vals_buf.unsafe_get(idx)
  } else {
    None
  }
}

///|
/// Inserts or updates `key` with `value` in amortized `O(1)` time, returning
/// the previous value if `key` was already present.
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
  guard self.find_slot(key, h) < 0 else { false }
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
/// Returns the existing value for `key`, or computes and inserts `init()` if
/// absent.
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
/// Atomically inspects, inserts, updates, or deletes `key` in a single hash
/// probe (inspired by OCaml Jane Street `Core` `Map.change`).
///
/// Calls `f(current_value)` once:
/// - `Some(v)` stores `v` (inserting if absent or updating in place if present).
/// - `None` removes the entry if present, or performs a no-op if absent.
///
/// # Example
/// ```mbt check
/// test {
///   let counts = @flat_map.FlatHashMap([("a", 1)])
///   counts.change("a", prev => Some(prev.unwrap_or(0) + 1))
///   counts.change("b", prev => Some(prev.unwrap_or(0) + 1))
///   counts.change("a", _ => None)
///   debug_inspect(counts.get("a"), content="None")
///   debug_inspect(counts.get("b"), content="Some(1)")
/// }
/// ```
pub fn[K : Hash + Eq, V] FlatHashMap::change(
  self : FlatHashMap[K, V],
  key : K,
  f : (V?) -> V? raise?,
) -> Unit raise? {
  let h = hash_key(key)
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
    self.keys_buf.unsafe_set(idx, Some(key))
    self.vals_buf.unsafe_set(idx, Some(val))
    self.len += 1
  }
}

///|
/// Inserts or updates `key` in a single hash probe using `f(current_value)`
/// (inspired by OCaml Jane Street `Core` `Map.update`).
pub fn[K : Hash + Eq, V] FlatHashMap::update(
  self : FlatHashMap[K, V],
  key : K,
  f : (V?) -> V raise?,
) -> Unit raise? {
  self.change(key, prev => Some(f(prev)))
}

///|
/// Removes `key` from the map in expected `O(1)` time and returns its value, or
/// `None` if absent.
pub fn[K : Hash + Eq, V] FlatHashMap::remove(
  self : FlatHashMap[K, V],
  key : K,
) -> V? {
  guard self.len > 0 else { None }
  let idx = self.find_slot(key, hash_key(key))
  guard idx >= 0 else { None }
  let prev = self.vals_buf.unsafe_get(idx)
  self.erase_slot(idx)
  prev
}

///|
/// Removes all entries in `O(capacity)` time while retaining allocated buckets.
pub fn[K, V] FlatHashMap::clear(self : FlatHashMap[K, V]) -> Unit {
  guard self.cap > 0 else { () }
  self.ctrl.fill(CTRL_EMPTY)
  self.keys_buf.fill(None)
  self.vals_buf.fill(None)
  self.len = 0
  self.growth_left = max_load_for(self.cap)
}

///|
/// Removes every entry for which `pred(key, value)` returns `true` and appends
/// the removed `(key, value)` pairs to `dst` in a single table scan (combining
/// Rust `extract_if` with Go-style caller-buffer reuse).
pub fn[K, V] FlatHashMap::extract_if(
  self : FlatHashMap[K, V],
  pred : (K, V) -> Bool raise?,
  dst : Array[(K, V)],
) -> Unit raise? {
  for i in 0..<self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 &&
      self.keys_buf.unsafe_get(i) is Some(k) &&
      self.vals_buf.unsafe_get(i) is Some(v) {
      if pred(k, v) {
        dst.push((k, v))
        self.erase_slot(i)
      }
    }
  }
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

// ── Iteration & Conversion ────────────────────────────────────────────

///|
/// Iterates over all `(key, value)` pairs in bucket order.
pub fn[K, V] FlatHashMap::iter(self : FlatHashMap[K, V]) -> Iter[(K, V)] {
  let mut i = 0
  Iter(
    fn() {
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
    },
    size_hint=self.len,
  )
}

///|
/// Iterates over all `(key, value)` pairs as a two-element iterator in bucket
/// order.
pub fn[K, V] FlatHashMap::iter2(self : FlatHashMap[K, V]) -> Iter2[K, V] {
  Iter2(self.iter())
}

///|
/// Iterates over all keys in bucket order.
pub fn[K, V] FlatHashMap::keys(self : FlatHashMap[K, V]) -> Iter[K] {
  let mut i = 0
  Iter(
    fn() {
      while i < self.cap {
        let cur = i
        i += 1
        if (self.ctrl.unsafe_get(cur).to_int() & 0x80) == 0 {
          return self.keys_buf.unsafe_get(cur)
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
/// Iterates over all values in bucket order.
pub fn[K, V] FlatHashMap::values(self : FlatHashMap[K, V]) -> Iter[V] {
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
pub fn[K, V] FlatHashMap::append_to(
  self : FlatHashMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  for k, v in self.iter2() {
    dst.push((k, v))
  }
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

// ── Trait Implementations ─────────────────────────────────────────────

///|
pub impl[K, V] Default for FlatHashMap[K, V] with fn default() {
  FlatHashMap::empty()
}

///|
pub impl[K : Hash + Eq, V : Eq] Eq for FlatHashMap[K, V] with fn equal(
  self,
  other,
) {
  guard self.len == other.len else { false }
  for k, v in self.iter2() {
    guard other.get(k) == Some(v) else { return false }
  }
  true
}

///|
pub impl[K : @debug.Debug, V : @debug.Debug] @debug.Debug for FlatHashMap[K, V] with fn to_repr(
  self,
) {
  @debug.Repr::opaque_(
    "FlatHashMap",
    @debug.Repr::map([ for k, v in self.iter2() => (Repr(k), Repr(v)) ]),
  )
}
