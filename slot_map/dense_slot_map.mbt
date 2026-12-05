// ── Types & Construction ──────────────────────────────────────────────

///|
priv struct DenseSlot {
  mut ver : UInt32
  // When live (odd ver): index into `keys_arr`/`vals_arr`.
  // When free (even ver): next free slot index or -1.
  mut pos_or_next : Int32
}

///|
/// Generational arena map that keeps all live keys and values packed densely in
/// contiguous arrays for cache-friendly `O(n)` iteration without scanning holes.
///
/// Inspired by Rust `slotmap::DenseSlotMap`.
///
/// # Example
/// ```mbt check
/// test {
///   let dsm : @slot_map.DenseSlotMap[Int32] = @slot_map.DenseSlotMap()
///   let k1 = dsm.insert(10)
///   let k2 = dsm.insert(20)
///   debug_inspect(dsm.remove(k1), content="Some(10)")
///   assert_eq(dsm.get(k2), Some(20))
///   assert_eq(dsm.values().collect(), [20])
/// }
/// ```
pub struct DenseSlotMap[T] {
  priv slots : Array[DenseSlot]
  priv keys_arr : Array[Key]
  priv vals_arr : Array[T]
  priv mut free_head : Int32
}

///|
/// Creates an empty `DenseSlotMap` with optional initial `capacity`.
/// Negative `capacity` values are clamped to `0`.
pub fn[T] DenseSlotMap::DenseSlotMap(capacity~ : Int32 = 0) -> DenseSlotMap[T] {
  let cap = if capacity < 0 { 0 } else { capacity }
  DenseSlotMap::{
    slots: Array(capacity=cap),
    keys_arr: Array(capacity=cap),
    vals_arr: Array(capacity=cap),
    free_head: -1,
  }
}

// ── Inspection ────────────────────────────────────────────────────────

///|
/// Returns the number of live entries in `O(1)` time.
pub fn[T] DenseSlotMap::length(self : DenseSlotMap[T]) -> Int32 {
  self.vals_arr.length()
}

///|
/// Returns `true` if no live entries are stored.
pub fn[T] DenseSlotMap::is_empty(self : DenseSlotMap[T]) -> Bool {
  self.vals_arr.is_empty()
}

// ── Lookup & Mutation ─────────────────────────────────────────────────

///|
/// Inserts `value` into the dense array in amortized `O(1)` time and returns
/// its generational `Key`.
pub fn[T] DenseSlotMap::insert(self : DenseSlotMap[T], value : T) -> Key {
  let dense_pos = self.vals_arr.length()
  let key = if self.free_head >= 0 {
    let idx = self.free_head
    let slot = self.slots[idx]
    self.free_head = slot.pos_or_next
    slot.ver = slot.ver + 1U
    slot.pos_or_next = dense_pos
    Key::{ idx: idx.reinterpret_as_uint(), ver: slot.ver, }
  } else {
    let idx = self.slots.length()
    self.slots.push(DenseSlot::{ ver: 1U, pos_or_next: dense_pos, })
    Key::{ idx: idx.reinterpret_as_uint(), ver: 1U, }
  }
  self.keys_arr.push(key)
  self.vals_arr.push(value)
  key
}

///|
/// Returns `true` if `key` refers to a live entry (`O(1)`).
pub fn[T] DenseSlotMap::contains(self : DenseSlotMap[T], key : Key) -> Bool {
  let idx = key.idx.reinterpret_as_int()
  guard key.ver != 0U && idx >= 0 && idx < self.slots.length() else { false }
  self.slots[idx].ver == key.ver
}

///|
/// Returns the value associated with `key` in `O(1)` time, or `None` if absent
/// or stale.
pub fn[T] DenseSlotMap::get(self : DenseSlotMap[T], key : Key) -> T? {
  let idx = key.idx.reinterpret_as_int()
  guard key.ver != 0U && idx >= 0 && idx < self.slots.length() else { None }
  let slot = self.slots[idx]
  if slot.ver == key.ver {
    Some(self.vals_arr[slot.pos_or_next])
  } else {
    None
  }
}

///|
/// Replaces the value for a live `key` in `O(1)` time. Returns `false` if
/// absent or stale.
pub fn[T] DenseSlotMap::set(
  self : DenseSlotMap[T],
  key : Key,
  value : T,
) -> Bool {
  let idx = key.idx.reinterpret_as_int()
  guard key.ver != 0U && idx >= 0 && idx < self.slots.length() else { false }
  let slot = self.slots[idx]
  if slot.ver == key.ver {
    self.vals_arr[slot.pos_or_next] = value
    true
  } else {
    false
  }
}

///|
/// Transforms the value for a live `key` in place in a single `O(1)` lookup.
/// Returns `false` without calling `f` if `key` is absent or stale.
pub fn[T] DenseSlotMap::update(
  self : DenseSlotMap[T],
  key : Key,
  f : (T) -> T raise?,
) -> Bool raise? {
  let idx = key.idx.reinterpret_as_int()
  guard key.ver != 0U && idx >= 0 && idx < self.slots.length() else { false }
  let slot = self.slots[idx]
  guard slot.ver == key.ver else { false }
  let pos = slot.pos_or_next
  self.vals_arr[pos] = f(self.vals_arr[pos])
  true
}

///|
/// Removes and returns the value for `key` in `O(1)` time via dense swap-remove,
/// keeping remaining values tightly packed. Returns `None` if absent or stale.
pub fn[T] DenseSlotMap::remove(self : DenseSlotMap[T], key : Key) -> T? {
  let idx = key.idx.reinterpret_as_int()
  guard key.ver != 0U && idx >= 0 && idx < self.slots.length() else { None }
  let slot = self.slots[idx]
  guard slot.ver == key.ver else { None }
  let dense_pos = slot.pos_or_next
  let last_pos = self.vals_arr.length() - 1
  let removed = self.vals_arr[dense_pos]
  if dense_pos != last_pos {
    let moved_key = self.keys_arr[last_pos]
    self.keys_arr[dense_pos] = moved_key
    self.vals_arr[dense_pos] = self.vals_arr[last_pos]
    self.slots[moved_key.idx.reinterpret_as_int()].pos_or_next = dense_pos
  }
  ignore(self.keys_arr.pop())
  ignore(self.vals_arr.pop())
  slot.ver = slot.ver + 1U
  slot.pos_or_next = self.free_head
  self.free_head = idx
  Some(removed)
}

///|
/// Removes all live entries in `O(n)` time and invalidates all outstanding keys.
pub fn[T] DenseSlotMap::clear(self : DenseSlotMap[T]) -> Unit {
  for key in self.keys_arr {
    let idx = key.idx.reinterpret_as_int()
    let slot = self.slots[idx]
    slot.ver = slot.ver + 1U
    slot.pos_or_next = self.free_head
    self.free_head = idx
  }
  self.keys_arr.clear()
  self.vals_arr.clear()
}

///|
/// Retains only live entries for which `pred(key, value)` returns `true`.
pub fn[T] DenseSlotMap::retain(
  self : DenseSlotMap[T],
  pred : (Key, T) -> Bool raise?,
) -> Unit raise? {
  let mut i = 0
  while i < self.vals_arr.length() {
    let key = self.keys_arr[i]
    let val = self.vals_arr[i]
    if pred(key, val) {
      i += 1
    } else {
      ignore(self.remove(key))
    }
  }
}

///|
/// Removes every live entry for which `pred(key, value)` returns `true` and
/// appends removed `(key, value)` pairs into `dst`.
pub fn[T] DenseSlotMap::extract_if(
  self : DenseSlotMap[T],
  pred : (Key, T) -> Bool raise?,
  dst : Array[(Key, T)],
) -> Unit raise? {
  let mut i = 0
  while i < self.vals_arr.length() {
    let key = self.keys_arr[i]
    let val = self.vals_arr[i]
    if pred(key, val) {
      dst.push((key, val))
      ignore(self.remove(key))
    } else {
      i += 1
    }
  }
}

///|
/// Moves all live `(key, value)` pairs into `dst` and invalidates all
/// outstanding keys (Go-style caller-buffer reuse).
pub fn[T] DenseSlotMap::drain_into(
  self : DenseSlotMap[T],
  dst : Array[(Key, T)],
) -> Unit {
  for i in 0..<self.vals_arr.length() {
    dst.push((self.keys_arr[i], self.vals_arr[i]))
  }
  self.clear()
}

///|
/// Appends all live `(key, value)` pairs in contiguous order into `dst`
/// (Go-style caller-buffer reuse).
pub fn[T] DenseSlotMap::append_to(
  self : DenseSlotMap[T],
  dst : Array[(Key, T)],
) -> Unit {
  for i in 0..<self.vals_arr.length() {
    dst.push((self.keys_arr[i], self.vals_arr[i]))
  }
}

// ── Iteration ─────────────────────────────────────────────────────────

///|
/// Iterates over all live values in contiguous memory order.
pub fn[T] DenseSlotMap::values(self : DenseSlotMap[T]) -> Iter[T] {
  self.vals_arr.iter()
}

///|
/// Iterates over all live keys in contiguous memory order.
pub fn[T] DenseSlotMap::keys(self : DenseSlotMap[T]) -> Iter[Key] {
  self.keys_arr.iter()
}

///|
/// Iterates over all live `(Key, T)` pairs in contiguous memory order.
pub fn[T] DenseSlotMap::iter(self : DenseSlotMap[T]) -> Iter[(Key, T)] {
  let mut i = 0
  Iter(
    fn() {
      guard i < self.vals_arr.length() else { None }
      let cur = i
      i += 1
      Some((self.keys_arr[cur], self.vals_arr[cur]))
    },
    size_hint=self.vals_arr.length(),
  )
}

///|
/// Iterates over all live `(Key, T)` pairs as a two-element iterator.
pub fn[T] DenseSlotMap::iter2(self : DenseSlotMap[T]) -> Iter2[Key, T] {
  Iter2(self.iter())
}

// ── Trait Implementations ─────────────────────────────────────────────

///|
pub impl[T] Default for DenseSlotMap[T] with fn default() {
  DenseSlotMap()
}

///|
pub impl[T : @debug.Debug] @debug.Debug for DenseSlotMap[T] with fn to_repr(
  self,
) {
  @debug.Repr::opaque_(
    "DenseSlotMap",
    @debug.Repr::map([ for k, v in self.iter2() => (Repr(k), Repr(v)) ]),
  )
}
