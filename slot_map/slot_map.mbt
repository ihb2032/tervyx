// SAFETY NOTE
// `vers`, `next_free`, and `vals` always share the same backing length
// `cap >= slot_len >= 0`. A slot `i < slot_len` holds an initialized value in
// `vals[i]` if and only if `(vers[i] & 1U) == 1U` (odd live version). Every
// `unsafe_get` / `unsafe_set` index is checked against `0 <= idx < slot_len`,
// and free-list indices stored in `free_head` / `next_free` always satisfy
// `0 <= idx < slot_len` (or `-1` sentinel).

///|
/// Generational arena map providing `O(1)` `insert`, `get`, `set`, and `remove`
/// with ABA-safe `Key` handles backed by flat Structure-of-Arrays (SoA) storage
/// (`FixedArray` `vers` / `next_free` and `UninitializedArray[T]` values with
/// zero per-slot heap objects, zero `Array` wrapper indirection, and zero
/// `Option` boxing).
///
/// Inspired by Rust `slotmap::SlotMap`.
///
/// # Example
/// ```mbt check
/// test {
///   let sm : @slot_map.SlotMap[String] = SlotMap()
///   let k = sm.insert("alpha")
///   debug_inspect(sm.get(k), content="Some(\"alpha\")")
///   debug_inspect(sm.remove(k), content="Some(\"alpha\")")
///   debug_inspect(sm.get(k), content="None")
/// }
/// ```
pub struct SlotMap[T] {
  priv mut vers : FixedArray[UInt32]
  priv mut next_free : FixedArray[Int32]
  priv mut vals : UninitializedArray[T]
  priv mut slot_len : Int32
  priv mut free_head : Int32
  priv mut len : Int32
}

///|
const SLOT_MAX_CAP : Int32 = 1073741824

///|
fn slot_grow_cap(
  cur_cap : Int32,
) -> Int32 where {
  proof_require: 0 <= cur_cap && cur_cap <= SLOT_MAX_CAP,
  proof_ensure: res => slot_grow_cap_post(cur_cap, res),
} {
  if cur_cap < 4 {
    8
  } else if cur_cap >= SLOT_MAX_CAP / 2 {
    SLOT_MAX_CAP
  } else {
    cur_cap * 2
  }
}

///|
#inline
fn next_live_ver(
  free_ver : UInt32,
) -> UInt32 where {
  proof_require: ver_is_free(free_ver),
  proof_ensure: res => ver_is_live(res) && res != 0U && res == free_ver + 1U,
} {
  free_ver + 1U
}

///|
#inline
fn next_free_ver(
  live_ver : UInt32,
) -> UInt32 where {
  proof_require: ver_is_live(live_ver),
  proof_ensure: res => ver_is_free(res) && res == live_ver + 1U,
} {
  live_ver + 1U
}

///|
/// Creates an empty `SlotMap` with optional initial slot `capacity`.
/// Negative `capacity` values are clamped to `0`.
pub fn[T] SlotMap::SlotMap(capacity~ : Int32 = 0) -> SlotMap[T] {
  let cap = clamp_nonneg(capacity)
  {
    vers: FixedArray::make(cap, 0U),
    next_free: FixedArray::make(cap, -1),
    vals: UninitializedArray::make(cap),
    slot_len: 0,
    free_head: -1,
    len: 0,
  }
}

///|
/// Returns the number of live entries in `O(1)` time.
#inline
pub fn[T] SlotMap::length(self : SlotMap[T]) -> Int32 {
  self.len
}

///|
/// Returns `true` if no live entries are stored.
#inline
pub fn[T] SlotMap::is_empty(self : SlotMap[T]) -> Bool {
  self.len == 0
}

///|
#inline(never)
fn[T] SlotMap::grow_slots(self : SlotMap[T]) -> Unit {
  let new_cap = slot_grow_cap(self.vers.length())
  let new_vers = FixedArray::make(new_cap, 0U)
  let new_next = FixedArray::make(new_cap, -1)
  if self.slot_len > 0 {
    self.vers.blit_to(new_vers, len=self.slot_len)
    self.next_free.blit_to(new_next, len=self.slot_len)
  }
  self.vals = UninitializedArray::make_and_blit(
    self.vals,
    allocate_len=new_cap,
    len=self.slot_len,
  )
  self.vers = new_vers
  self.next_free = new_next
}

///|
fn[T] SlotMap::alloc_slot(self : SlotMap[T]) -> Key {
  if self.free_head >= 0 {
    let idx = self.free_head
    self.free_head = self.next_free.unsafe_get(idx)
    self.next_free.unsafe_set(idx, -1)
    // Free slots hold an even version; incrementing yields an odd, non-zero live version.
    let ver = next_live_ver(self.vers.unsafe_get(idx))
    self.vers.unsafe_set(idx, ver)
    { idx: idx.reinterpret_as_uint(), ver, }
  } else {
    let idx = self.slot_len
    if idx == self.vers.length() {
      self.grow_slots()
    }
    self.vers.unsafe_set(idx, 1U)
    self.next_free.unsafe_set(idx, -1)
    self.slot_len = idx + 1
    { idx: idx.reinterpret_as_uint(), ver: 1U, }
  }
}

///|
/// Inserts `value` in amortized `O(1)` time and returns its generational `Key`.
#owned(value)
pub fn[T] SlotMap::insert(self : SlotMap[T], value : T) -> Key {
  let key = self.alloc_slot()
  self.vals[key.idx.reinterpret_as_int()] = value
  self.len += 1
  key
}

///|
/// Reserves a `Key`, invokes `f(key)` to construct the value (useful for
/// self-referential nodes), stores the result, and returns `key`.
///
/// If `f(key)` raises an error, the reserved slot is returned to the free list
/// with an advanced even version so `key` is permanently invalidated and the
/// map remains consistent.
#locals(f)
pub fn[T] SlotMap::insert_with_key(
  self : SlotMap[T],
  f : (Key) -> T raise?,
) -> Key raise? {
  let key = self.alloc_slot()
  let idx = key.idx.reinterpret_as_int()
  errdefer {
    self.vers.unsafe_set(idx, next_free_ver(key.ver))
    self.next_free.unsafe_set(idx, self.free_head)
    self.free_head = idx
  }
  let val = f(key)
  self.vals[idx] = val
  self.len += 1
  key
}

///|
/// Returns `true` if `key` currently refers to a live entry (`O(1)`).
pub fn[T] SlotMap::contains(self : SlotMap[T], key : Key) -> Bool {
  let idx = key.idx.reinterpret_as_int()
  key.ver != 0U &&
  idx >= 0 &&
  idx < self.slot_len &&
  self.vers.unsafe_get(idx) == key.ver
}

///|
/// Returns the value associated with `key` in `O(1)` time, or `None` if absent
/// or stale.
pub fn[T] SlotMap::get(self : SlotMap[T], key : Key) -> T? {
  let idx = key.idx.reinterpret_as_int()
  if key.ver != 0U &&
    idx >= 0 &&
    idx < self.slot_len &&
    self.vers.unsafe_get(idx) == key.ver {
    Some(self.vals[idx])
  } else {
    None
  }
}

///|
/// Replaces the value for a live `key` in `O(1)` time. Returns `false` if
/// absent or stale.
#owned(value)
pub fn[T] SlotMap::set(self : SlotMap[T], key : Key, value : T) -> Bool {
  let idx = key.idx.reinterpret_as_int()
  if key.ver != 0U &&
    idx >= 0 &&
    idx < self.slot_len &&
    self.vers.unsafe_get(idx) == key.ver {
    self.vals[idx] = value
    true
  } else {
    false
  }
}

///|
/// Transforms the value for a live `key` in place in a single `O(1)` lookup.
/// Returns `false` without calling `f` if `key` is absent or stale.
#locals(f)
pub fn[T] SlotMap::update(
  self : SlotMap[T],
  key : Key,
  f : (T) -> T raise?,
) -> Bool raise? {
  let idx = key.idx.reinterpret_as_int()
  guard key.ver != 0U &&
    idx >= 0 &&
    idx < self.slot_len &&
    self.vers.unsafe_get(idx) == key.ver else {
    false
  }
  self.vals[idx] = f(self.vals[idx])
  true
}

///|
/// Removes and returns the value associated with `key` in `O(1)` time,
/// invalidating `key` permanently. Returns `None` if absent or stale.
pub fn[T] SlotMap::remove(self : SlotMap[T], key : Key) -> T? {
  let idx = key.idx.reinterpret_as_int()
  guard key.ver != 0U && idx >= 0 && idx < self.slot_len else { None }
  let ver = self.vers.unsafe_get(idx)
  guard ver == key.ver else { None }
  let removed = self.vals[idx]
  // Advance to even (free) version so old keys can never match again.
  self.vers.unsafe_set(idx, next_free_ver(ver))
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
  for i in 0..<self.slot_len {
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
#locals(pred)
pub fn[T] SlotMap::retain(
  self : SlotMap[T],
  pred : (Key, T) -> Bool raise?,
) -> Unit raise? {
  let vers = self.vers
  let next_free = self.next_free
  for i in 0..<self.slot_len {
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
#locals(pred)
pub fn[T] SlotMap::extract_if(
  self : SlotMap[T],
  pred : (Key, T) -> Bool raise?,
  dst : Array[(Key, T)],
) -> Unit raise? {
  let vers = self.vers
  let next_free = self.next_free
  for i in 0..<self.slot_len {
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
  for i in 0..<self.slot_len {
    let ver = vers.unsafe_get(i)
    if (ver & 1U) == 1U {
      dst.push(({ idx: i.reinterpret_as_uint(), ver, }, vals[i]))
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
  for i in 0..<self.slot_len {
    let ver = vers.unsafe_get(i)
    if (ver & 1U) == 1U {
      dst.push(({ idx: i.reinterpret_as_uint(), ver, }, vals[i]))
    }
  }
}

///|
/// Collects all live `(Key, T)` pairs into a fresh `Array[(Key, T)]`.
pub fn[T] SlotMap::to_array(self : SlotMap[T]) -> Array[(Key, T)] {
  let out : Array[(Key, T)] = Array(capacity=self.len)
  self.append_to(out)
  out
}

///|
/// Visits every live `(Key, T)` entry in slot order without allocating an
/// iterator.
#locals(f)
pub fn[T] SlotMap::each(
  self : SlotMap[T],
  f : (Key, T) -> Unit raise?,
) -> Unit raise? {
  let vers = self.vers
  let vals = self.vals
  let len = self.slot_len
  for i in 0..<len {
    let ver = vers.unsafe_get(i)
    if (ver & 1U) == 1U {
      f({ idx: i.reinterpret_as_uint(), ver, }, vals[i])
    }
  }
}

///|
/// Iterates over all live values in slot order.
pub fn[T] SlotMap::values(self : SlotMap[T]) -> Iter[T] {
  let vers = self.vers
  let vals = self.vals
  let len = self.slot_len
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
  let len = self.slot_len
  let mut idx = 0
  Iter(
    fn() {
      while idx < len {
        let cur = idx
        idx += 1
        let ver = vers.unsafe_get(cur)
        if (ver & 1U) == 1U {
          return Some({ idx: cur.reinterpret_as_uint(), ver, })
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
  let len = self.slot_len
  let mut idx = 0
  Iter(
    fn() {
      while idx < len {
        let cur = idx
        idx += 1
        let ver = vers.unsafe_get(cur)
        if (ver & 1U) == 1U {
          return Some(({ idx: cur.reinterpret_as_uint(), ver, }, vals[cur]))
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
