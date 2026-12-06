// ── Types & Construction ──────────────────────────────────────────────

///|
/// Generational arena map providing `O(1)` `insert`, `get`, `set`, and `remove`
/// with ABA-safe `Key` handles backed by flat Structure-of-Arrays (SoA) storage
/// (`vers`, `next_free`, and `UninitializedArray[T]` values with zero per-slot
/// heap objects and zero `Option` boxing).
///
/// Inspired by Rust `slotmap::SlotMap`.
///
/// # Example
/// ```mbt check
/// test {
///   let sm : @slot_map.SlotMap[String] = @slot_map.SlotMap()
///   let k = sm.insert("alpha")
///   debug_inspect(sm.get(k), content="Some(\"alpha\")")
///   debug_inspect(sm.remove(k), content="Some(\"alpha\")")
///   debug_inspect(sm.get(k), content="None")
/// }
/// ```
pub struct SlotMap[T] {
  priv vers : Array[UInt32]
  priv next_free : Array[Int32]
  priv mut vals : UninitializedArray[T]
  priv mut free_head : Int32
  priv mut len : Int32
}

///|
fn clamp_nonneg(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: res => res >= 0 && (capacity >= 0 → res == capacity),
} {
  if capacity < 0 {
    0
  } else {
    capacity
  }
}

///|
/// Creates an empty `SlotMap` with optional initial slot `capacity`.
/// Negative `capacity` values are clamped to `0`.
pub fn[T] SlotMap::SlotMap(capacity~ : Int32 = 0) -> SlotMap[T] {
  let cap = clamp_nonneg(capacity)
  SlotMap::{
    vers: Array(capacity=cap),
    next_free: Array(capacity=cap),
    vals: UninitializedArray::make(cap),
    free_head: -1,
    len: 0,
  }
}

// ── Inspection ────────────────────────────────────────────────────────

///|
/// Returns the number of live entries in `O(1)` time.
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
  self.vers.length()
}

// ── Internal Slot Allocation ──────────────────────────────────────────

///|
fn[T] SlotMap::ensure_vals_cap(self : SlotMap[T], needed : Int32) -> Unit {
  let cur_cap = self.vals.length()
  if needed <= cur_cap {
    return
  }
  let new_cap = if cur_cap == 0 { 8 } else { cur_cap * 2 }
  self.vals = UninitializedArray::make_and_blit(
    self.vals,
    allocate_len=new_cap,
    len=self.vers.length(),
  )
}

///|
fn[T] SlotMap::alloc_slot(self : SlotMap[T]) -> Key {
  if self.free_head >= 0 {
    let idx = self.free_head
    self.free_head = self.next_free.unsafe_get(idx)
    self.next_free.unsafe_set(idx, -1)
    // Free slots hold an even version; incrementing yields an odd, non-zero live version.
    let ver = self.vers.unsafe_get(idx) + 1U
    self.vers.unsafe_set(idx, ver)
    Key::{ idx: idx.reinterpret_as_uint(), ver, }
  } else {
    let idx = self.vers.length()
    self.ensure_vals_cap(idx + 1)
    self.vers.push(1U)
    self.next_free.push(-1)
    Key::{ idx: idx.reinterpret_as_uint(), ver: 1U, }
  }
}

// ── Lookup & Mutation ─────────────────────────────────────────────────

///|
/// Inserts `value` in amortized `O(1)` time and returns its generational `Key`.
pub fn[T] SlotMap::insert(self : SlotMap[T], value : T) -> Key {
  let key = self.alloc_slot()
  self.vals[key.idx.reinterpret_as_int()] = value
  self.len += 1
  key
}

///|
/// Reserves a `Key`, invokes `f(key)` to construct the value (useful for
/// self-referential nodes), stores the result, and returns `key`.
pub fn[T] SlotMap::insert_with_key(
  self : SlotMap[T],
  f : (Key) -> T raise?,
) -> Key raise? {
  let key = self.alloc_slot()
  let val = f(key)
  self.vals[key.idx.reinterpret_as_int()] = val
  self.len += 1
  key
}

///|
/// Returns `true` if `key` currently refers to a live entry (`O(1)`).
pub fn[T] SlotMap::contains(self : SlotMap[T], key : Key) -> Bool {
  guard key.ver != 0U && key.idx < self.vers.length().reinterpret_as_uint() else {
    false
  }
  self.vers.unsafe_get(key.idx.reinterpret_as_int()) == key.ver
}

///|
/// Returns the value associated with `key` in `O(1)` time, or `None` if absent
/// or stale.
pub fn[T] SlotMap::get(self : SlotMap[T], key : Key) -> T? {
  guard key.ver != 0U && key.idx < self.vers.length().reinterpret_as_uint() else {
    None
  }
  let idx = key.idx.reinterpret_as_int()
  if self.vers.unsafe_get(idx) == key.ver {
    Some(self.vals[idx])
  } else {
    None
  }
}

///|
/// Replaces the value for a live `key` in `O(1)` time. Returns `false` if
/// absent or stale.
pub fn[T] SlotMap::set(self : SlotMap[T], key : Key, value : T) -> Bool {
  guard key.ver != 0U && key.idx < self.vers.length().reinterpret_as_uint() else {
    false
  }
  let idx = key.idx.reinterpret_as_int()
  if self.vers.unsafe_get(idx) == key.ver {
    self.vals[idx] = value
    true
  } else {
    false
  }
}

///|
/// Transforms the value for a live `key` in place in a single `O(1)` lookup.
/// Returns `false` without calling `f` if `key` is absent or stale.
pub fn[T] SlotMap::update(
  self : SlotMap[T],
  key : Key,
  f : (T) -> T raise?,
) -> Bool raise? {
  guard key.ver != 0U && key.idx < self.vers.length().reinterpret_as_uint() else {
    false
  }
  let idx = key.idx.reinterpret_as_int()
  guard self.vers.unsafe_get(idx) == key.ver else { false }
  self.vals[idx] = f(self.vals[idx])
  true
}

///|
/// Removes and returns the value associated with `key` in `O(1)` time,
/// invalidating `key` permanently. Returns `None` if absent or stale.
pub fn[T] SlotMap::remove(self : SlotMap[T], key : Key) -> T? {
  guard key.ver != 0U && key.idx < self.vers.length().reinterpret_as_uint() else {
    None
  }
  let idx = key.idx.reinterpret_as_int()
  let ver = self.vers.unsafe_get(idx)
  guard ver == key.ver else { None }
  let removed = self.vals[idx]
  // Advance to even (free) version so old keys can never match again.
  self.vers.unsafe_set(idx, ver + 1U)
  self.next_free.unsafe_set(idx, self.free_head)
  self.free_head = idx
  self.len -= 1
  Some(removed)
}

///|
/// Removes all live entries in `O(slot_count)` time while advancing their
/// versions so existing keys remain permanently invalidated.
pub fn[T] SlotMap::clear(self : SlotMap[T]) -> Unit {
  let vers = self.vers
  let next_free = self.next_free
  for i in 0..<vers.length() {
    let ver = vers.unsafe_get(i)
    if (ver & 1U) == 1U {
      vers.unsafe_set(i, ver + 1U)
      next_free.unsafe_set(i, self.free_head)
      self.free_head = i
    }
  }
  self.vals = UninitializedArray::make(self.vals.length())
  self.len = 0
}

///|
/// Retains only live entries for which `pred(key, value)` returns `true`.
pub fn[T] SlotMap::retain(
  self : SlotMap[T],
  pred : (Key, T) -> Bool raise?,
) -> Unit raise? {
  let vers = self.vers
  let next_free = self.next_free
  for i in 0..<vers.length() {
    let ver = vers.unsafe_get(i)
    if (ver & 1U) == 1U {
      let key = Key::{ idx: i.reinterpret_as_uint(), ver, }
      if !pred(key, self.vals[i]) {
        vers.unsafe_set(i, ver + 1U)
        next_free.unsafe_set(i, self.free_head)
        self.free_head = i
        self.len -= 1
      }
    }
  }
}

///|
/// Removes every live entry for which `pred(key, value)` returns `true` and
/// appends removed `(key, value)` pairs into `dst` (Rust `extract_if` + Go
/// caller-buffer reuse).
pub fn[T] SlotMap::extract_if(
  self : SlotMap[T],
  pred : (Key, T) -> Bool raise?,
  dst : Array[(Key, T)],
) -> Unit raise? {
  let vers = self.vers
  let next_free = self.next_free
  for i in 0..<vers.length() {
    let ver = vers.unsafe_get(i)
    if (ver & 1U) == 1U {
      let key = Key::{ idx: i.reinterpret_as_uint(), ver, }
      let v = self.vals[i]
      if pred(key, v) {
        dst.push((key, v))
        vers.unsafe_set(i, ver + 1U)
        next_free.unsafe_set(i, self.free_head)
        self.free_head = i
        self.len -= 1
      }
    }
  }
}

///|
/// Removes all live entries, invalidating their keys, and appends every
/// `(key, value)` pair into `dst` (Go-style caller-buffer reuse).
pub fn[T] SlotMap::drain_into(self : SlotMap[T], dst : Array[(Key, T)]) -> Unit {
  let vers = self.vers
  let next_free = self.next_free
  let vals = self.vals
  for i in 0..<vers.length() {
    let ver = vers.unsafe_get(i)
    if (ver & 1U) == 1U {
      dst.push((Key::{ idx: i.reinterpret_as_uint(), ver, }, vals[i]))
      vers.unsafe_set(i, ver + 1U)
      next_free.unsafe_set(i, self.free_head)
      self.free_head = i
    }
  }
  self.vals = UninitializedArray::make(self.vals.length())
  self.len = 0
}

///|
/// Appends all live `(key, value)` pairs into `dst` without allocating an
/// intermediate array (Go-style caller-buffer reuse).
pub fn[T] SlotMap::append_to(self : SlotMap[T], dst : Array[(Key, T)]) -> Unit {
  let vers = self.vers
  let vals = self.vals
  for i in 0..<vers.length() {
    let ver = vers.unsafe_get(i)
    if (ver & 1U) == 1U {
      dst.push((Key::{ idx: i.reinterpret_as_uint(), ver, }, vals[i]))
    }
  }
}

// ── Iteration ─────────────────────────────────────────────────────────

///|
/// Iterates over all live values in slot order.
pub fn[T] SlotMap::values(self : SlotMap[T]) -> Iter[T] {
  let vers = self.vers
  let vals = self.vals
  let len = vers.length()
  let mut idx = 0
  Iter(
    fn() {
      while idx < len {
        let cur = idx
        idx += 1
        if (vers.unsafe_get(cur) & 1U) == 1U {
          return Some(vals[cur])
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
/// Iterates over all live keys in slot order.
pub fn[T] SlotMap::keys(self : SlotMap[T]) -> Iter[Key] {
  let vers = self.vers
  let len = vers.length()
  let mut idx = 0
  Iter(
    fn() {
      while idx < len {
        let cur = idx
        idx += 1
        let ver = vers.unsafe_get(cur)
        if (ver & 1U) == 1U {
          return Some(Key::{ idx: cur.reinterpret_as_uint(), ver, })
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
/// Iterates over all live `(Key, T)` pairs in slot order.
pub fn[T] SlotMap::iter(self : SlotMap[T]) -> Iter[(Key, T)] {
  let vers = self.vers
  let vals = self.vals
  let len = vers.length()
  let mut idx = 0
  Iter(
    fn() {
      while idx < len {
        let cur = idx
        idx += 1
        let ver = vers.unsafe_get(cur)
        if (ver & 1U) == 1U {
          return Some(
            (Key::{ idx: cur.reinterpret_as_uint(), ver, }, vals[cur]),
          )
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
/// Iterates over all live `(Key, T)` pairs as a two-element iterator.
pub fn[T] SlotMap::iter2(self : SlotMap[T]) -> Iter2[Key, T] {
  Iter2(self.iter())
}

// ── Trait Implementations ─────────────────────────────────────────────

///|
pub impl[T] Default for SlotMap[T] with fn default() {
  SlotMap()
}

///|
pub impl[T : @debug.Debug] @debug.Debug for SlotMap[T] with fn to_repr(self) {
  @debug.Repr::opaque_(
    "SlotMap",
    @debug.Repr::map([ for k, v in self.iter2() => (Repr(k), Repr(v)) ]),
  )
}
