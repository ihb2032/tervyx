///|
priv struct Slot[T] {
  mut ver : UInt32
  mut next_free : Int32
  mut value : T?
}

///|
/// Generational arena map providing O(1) `insert`, `get`, `set`, and `remove`
/// with ABA-safe `Key` handles backed by a flat contiguous slot array.
///
/// Inspired by Rust `slotmap::SlotMap`.
pub struct SlotMap[T] {
  priv slots : Array[Slot[T]]
  priv mut free_head : Int32
  priv mut len : Int32
}

///|
/// Creates an empty `SlotMap` with optional initial slot `capacity`.
pub fn[T] SlotMap::new(capacity~ : Int32 = 0) -> SlotMap[T] {
  let cap = if capacity < 0 { 0 } else { capacity }
  SlotMap::{ slots: Array(capacity=cap), free_head: -1, len: 0, }
}

///|
/// Returns the number of live entries.
pub fn[T] SlotMap::length(self : SlotMap[T]) -> Int32 {
  self.len
}

///|
/// Returns `true` if no live entries are stored.
pub fn[T] SlotMap::is_empty(self : SlotMap[T]) -> Bool {
  self.len == 0
}

///|
/// Returns the total number of allocated slots (live + reusable free slots).
pub fn[T] SlotMap::slot_count(self : SlotMap[T]) -> Int32 {
  self.slots.length()
}

///|
fn[T] SlotMap::alloc_slot(self : SlotMap[T]) -> (Int32, UInt32) {
  if self.free_head >= 0 {
    let idx = self.free_head
    let slot = self.slots[idx]
    self.free_head = slot.next_free
    slot.next_free = -1
    // Free slots hold an even version; incrementing yields an odd, non-zero live version.
    slot.ver = slot.ver + 1U
    (idx, slot.ver)
  } else {
    let idx = self.slots.length()
    self.slots.push(Slot::{ ver: 1U, next_free: -1, value: None, })
    (idx, 1U)
  }
}

///|
/// Inserts `value` and returns its unique generational `Key`.
pub fn[T] SlotMap::insert(self : SlotMap[T], value : T) -> Key {
  let (idx, ver) = self.alloc_slot()
  self.slots[idx].value = Some(value)
  self.len += 1
  Key::{ idx: idx.reinterpret_as_uint(), ver, }
}

///|
/// Reserves a `Key`, invokes `f(key)` to construct the value (useful for
/// self-referential nodes), stores the result, and returns `key`.
pub fn[T] SlotMap::insert_with_key(
  self : SlotMap[T],
  f : (Key) -> T raise?,
) -> Key raise? {
  let (idx, ver) = self.alloc_slot()
  let key = Key::{ idx: idx.reinterpret_as_uint(), ver, }
  let val = f(key)
  self.slots[idx].value = Some(val)
  self.len += 1
  key
}

///|
/// Returns `true` if `key` currently refers to a live entry.
pub fn[T] SlotMap::contains_key(self : SlotMap[T], key : Key) -> Bool {
  let idx = key.idx.reinterpret_as_int()
  if key.ver == 0U || idx < 0 || idx >= self.slots.length() {
    return false
  }
  self.slots[idx].ver == key.ver
}

///|
/// Returns the value associated with `key`, or `None` if absent or stale.
pub fn[T] SlotMap::get(self : SlotMap[T], key : Key) -> T? {
  let idx = key.idx.reinterpret_as_int()
  if key.ver == 0U || idx < 0 || idx >= self.slots.length() {
    return None
  }
  let slot = self.slots[idx]
  if slot.ver == key.ver {
    slot.value
  } else {
    None
  }
}

///|
/// Replaces the value for a live `key`. Returns `false` if absent or stale.
pub fn[T] SlotMap::set(self : SlotMap[T], key : Key, value : T) -> Bool {
  let idx = key.idx.reinterpret_as_int()
  if key.ver == 0U || idx < 0 || idx >= self.slots.length() {
    return false
  }
  let slot = self.slots[idx]
  if slot.ver == key.ver {
    slot.value = Some(value)
    true
  } else {
    false
  }
}

///|
/// Removes and returns the value associated with `key`, invalidating `key`
/// permanently. Returns `None` if absent or stale.
pub fn[T] SlotMap::remove(self : SlotMap[T], key : Key) -> T? {
  let idx = key.idx.reinterpret_as_int()
  if key.ver == 0U || idx < 0 || idx >= self.slots.length() {
    return None
  }
  let slot = self.slots[idx]
  if slot.ver != key.ver {
    return None
  }
  let removed = slot.value
  slot.value = None
  // Advance to even (free) version so old keys can never match again.
  slot.ver = slot.ver + 1U
  slot.next_free = self.free_head
  self.free_head = idx
  self.len -= 1
  removed
}

///|
/// Removes all live entries while advancing their versions so existing keys
/// remain permanently invalidated.
pub fn[T] SlotMap::clear(self : SlotMap[T]) -> Unit {
  for i in 0..<self.slots.length() {
    let slot = self.slots[i]
    if (slot.ver & 1U) == 1U {
      slot.value = None
      slot.ver = slot.ver + 1U
      slot.next_free = self.free_head
      self.free_head = i
    }
  }
  self.len = 0
}

///|
/// Retains only live entries for which `pred(key, value)` returns `true`.
pub fn[T] SlotMap::retain(
  self : SlotMap[T],
  pred : (Key, T) -> Bool raise?,
) -> Unit raise? {
  for i in 0..<self.slots.length() {
    let slot = self.slots[i]
    if (slot.ver & 1U) == 1U && slot.value is Some(v) {
      let key = Key::{ idx: i.reinterpret_as_uint(), ver: slot.ver, }
      if !pred(key, v) {
        slot.value = None
        slot.ver = slot.ver + 1U
        slot.next_free = self.free_head
        self.free_head = i
        self.len -= 1
      }
    }
  }
}

///|
/// Removes all live entries and returns them as an `Array[(Key, T)]`.
pub fn[T] SlotMap::drain(self : SlotMap[T]) -> Array[(Key, T)] {
  let out : Array[(Key, T)] = Array(capacity=self.len)
  for i in 0..<self.slots.length() {
    let slot = self.slots[i]
    if (slot.ver & 1U) == 1U && slot.value is Some(v) {
      let key = Key::{ idx: i.reinterpret_as_uint(), ver: slot.ver, }
      out.push((key, v))
      slot.value = None
      slot.ver = slot.ver + 1U
      slot.next_free = self.free_head
      self.free_head = i
    }
  }
  self.len = 0
  out
}

///|
/// Iterates over all live values.
pub fn[T] SlotMap::values(self : SlotMap[T]) -> Iter[T] {
  let mut idx = 0
  Iter(fn() {
    while idx < self.slots.length() {
      let slot = self.slots[idx]
      idx += 1
      if (slot.ver & 1U) == 1U {
        return slot.value
      }
    }
    None
  })
}

///|
/// Iterates over all live keys.
pub fn[T] SlotMap::keys(self : SlotMap[T]) -> Iter[Key] {
  let mut idx = 0
  Iter(fn() {
    while idx < self.slots.length() {
      let cur = idx
      let slot = self.slots[cur]
      idx += 1
      if (slot.ver & 1U) == 1U {
        return Some(Key::{ idx: cur.reinterpret_as_uint(), ver: slot.ver, })
      }
    }
    None
  })
}

///|
/// Iterates over all live `(Key, T)` pairs.
pub fn[T] SlotMap::iter2(self : SlotMap[T]) -> Iter2[Key, T] {
  let mut idx = 0
  Iter2(
    Iter(fn() {
      while idx < self.slots.length() {
        let cur = idx
        let slot = self.slots[cur]
        idx += 1
        if (slot.ver & 1U) == 1U && slot.value is Some(v) {
          return Some(
            (Key::{ idx: cur.reinterpret_as_uint(), ver: slot.ver, }, v),
          )
        }
      }
      None
    }),
  )
}
