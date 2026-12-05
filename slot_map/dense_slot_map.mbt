///|
priv struct DenseSlot {
  mut ver : UInt32
  // When live (odd ver): index into `keys`/`vals`. When free (even ver): next free slot or -1.
  mut pos_or_next : Int32
}

///|
/// Generational arena map that keeps all live keys and values packed densely in
/// contiguous arrays for cache-friendly O(N) iteration without scanning holes.
///
/// Inspired by Rust `slotmap::DenseSlotMap`.
pub struct DenseSlotMap[T] {
  priv slots : Array[DenseSlot]
  priv keys_arr : Array[Key]
  priv vals_arr : Array[T]
  priv mut free_head : Int32
}

///|
/// Creates an empty `DenseSlotMap` with optional initial `capacity`.
pub fn[T] DenseSlotMap::new(capacity~ : Int32 = 0) -> DenseSlotMap[T] {
  let cap = if capacity < 0 { 0 } else { capacity }
  DenseSlotMap::{
    slots: Array(capacity=cap),
    keys_arr: Array(capacity=cap),
    vals_arr: Array(capacity=cap),
    free_head: -1,
  }
}

///|
/// Returns the number of live entries.
pub fn[T] DenseSlotMap::length(self : DenseSlotMap[T]) -> Int32 {
  self.vals_arr.length()
}

///|
/// Returns `true` if no live entries are stored.
pub fn[T] DenseSlotMap::is_empty(self : DenseSlotMap[T]) -> Bool {
  self.vals_arr.is_empty()
}

///|
/// Inserts `value` into the dense array and returns its generational `Key`.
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
/// Returns `true` if `key` refers to a live entry.
pub fn[T] DenseSlotMap::contains_key(self : DenseSlotMap[T], key : Key) -> Bool {
  let idx = key.idx.reinterpret_as_int()
  if key.ver == 0U || idx < 0 || idx >= self.slots.length() {
    return false
  }
  self.slots[idx].ver == key.ver
}

///|
/// Returns the value associated with `key`, or `None` if absent or stale.
pub fn[T] DenseSlotMap::get(self : DenseSlotMap[T], key : Key) -> T? {
  let idx = key.idx.reinterpret_as_int()
  if key.ver == 0U || idx < 0 || idx >= self.slots.length() {
    return None
  }
  let slot = self.slots[idx]
  if slot.ver == key.ver {
    Some(self.vals_arr[slot.pos_or_next])
  } else {
    None
  }
}

///|
/// Replaces the value for a live `key`. Returns `false` if absent or stale.
pub fn[T] DenseSlotMap::set(
  self : DenseSlotMap[T],
  key : Key,
  value : T,
) -> Bool {
  let idx = key.idx.reinterpret_as_int()
  if key.ver == 0U || idx < 0 || idx >= self.slots.length() {
    return false
  }
  let slot = self.slots[idx]
  if slot.ver == key.ver {
    self.vals_arr[slot.pos_or_next] = value
    true
  } else {
    false
  }
}

///|
/// Removes and returns the value for `key` in O(1) via dense `swap_remove`,
/// keeping the remaining values tightly packed.
pub fn[T] DenseSlotMap::remove(self : DenseSlotMap[T], key : Key) -> T? {
  let idx = key.idx.reinterpret_as_int()
  if key.ver == 0U || idx < 0 || idx >= self.slots.length() {
    return None
  }
  let slot = self.slots[idx]
  if slot.ver != key.ver {
    return None
  }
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
/// Removes all live entries and invalidates all outstanding keys.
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
pub fn[T] DenseSlotMap::iter2(self : DenseSlotMap[T]) -> Iter2[Key, T] {
  let mut i = 0
  Iter2(
    Iter(fn() {
      if i < self.vals_arr.length() {
        let cur = i
        i += 1
        Some((self.keys_arr[cur], self.vals_arr[cur]))
      } else {
        None
      }
    }),
  )
}
