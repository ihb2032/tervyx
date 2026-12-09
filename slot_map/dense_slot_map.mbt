// SAFETY NOTE
// `vers` and `pos_or_next` have equal length; `keys_arr` and `vals_arr` have
// equal length. Every live slot `idx` with odd `vers[idx]` stores a valid
// dense index `pos_or_next[idx] < vals_arr.length()`, and every key lookup
// checks `key.idx < vers.length()` (unsigned) before unchecked indexing.

///|
/// Generational arena map that keeps all live keys and values packed densely in
/// contiguous arrays for cache-friendly `O(n)` iteration without scanning holes.
///
/// Uses flat Structure-of-Arrays (SoA) metadata (`vers` + `pos_or_next`) with
/// zero per-slot heap object allocation. Inspired by Rust `slotmap::DenseSlotMap`.
///
/// # Example
/// ```mbt check
/// test {
///   let dsm : @slot_map.DenseSlotMap[Int32] = DenseSlotMap()
///   let k1 = dsm.insert(10)
///   let k2 = dsm.insert(20)
///   debug_inspect(dsm.remove(k1), content="Some(10)")
///   assert_eq(dsm.get(k2), Some(20))
///   assert_eq(dsm.values().collect(), [20])
/// }
/// ```
pub struct DenseSlotMap[T] {
  priv vers : Array[UInt32]
  // When live (odd ver): index into `keys_arr`/`vals_arr`.
  // When free (even ver): next free slot index or -1.
  priv pos_or_next : Array[Int32]
  priv keys_arr : Array[Key]
  priv vals_arr : Array[T]
  priv mut free_head : Int32
}

///|
/// Creates an empty `DenseSlotMap` with optional initial `capacity`.
/// Negative `capacity` values are clamped to `0`.
pub fn[T] DenseSlotMap::DenseSlotMap(capacity~ : Int32 = 0) -> DenseSlotMap[T] {
  let cap = clamp_nonneg(capacity)
  {
    vers: Array(capacity=cap),
    pos_or_next: Array(capacity=cap),
    keys_arr: Array(capacity=cap),
    vals_arr: Array(capacity=cap),
    free_head: -1,
  }
}

///|
/// Returns the number of live entries in `O(1)` time.
#inline
pub fn[T] DenseSlotMap::length(self : DenseSlotMap[T]) -> Int32 {
  self.vals_arr.length()
}

///|
/// Returns `true` if no live entries are stored.
#inline
pub fn[T] DenseSlotMap::is_empty(self : DenseSlotMap[T]) -> Bool {
  self.vals_arr.is_empty()
}

///|
/// Inserts `value` into the dense array in amortized `O(1)` time and returns
/// its generational `Key`.
#owned(value)
pub fn[T] DenseSlotMap::insert(self : DenseSlotMap[T], value : T) -> Key {
  let dense_pos = self.vals_arr.length()
  let key : Key = if self.free_head >= 0 {
    let idx = self.free_head
    self.free_head = self.pos_or_next.unsafe_get(idx)
    let ver = self.vers.unsafe_get(idx) + 1U
    self.vers.unsafe_set(idx, ver)
    self.pos_or_next.unsafe_set(idx, dense_pos)
    { idx: idx.reinterpret_as_uint(), ver, }
  } else {
    let idx = self.vers.length()
    self.vers.push(1U)
    self.pos_or_next.push(dense_pos)
    { idx: idx.reinterpret_as_uint(), ver: 1U, }
  }
  self.keys_arr.push(key)
  self.vals_arr.push(value)
  key
}

///|
/// Returns `true` if `key` refers to a live entry (`O(1)`).
pub fn[T] DenseSlotMap::contains(self : DenseSlotMap[T], key : Key) -> Bool {
  guard key.ver != 0U && key.idx < self.vers.length().reinterpret_as_uint() else {
    false
  }
  self.vers.unsafe_get(key.idx.reinterpret_as_int()) == key.ver
}

///|
/// Returns the value associated with `key` in `O(1)` time, or `None` if absent
/// or stale.
pub fn[T] DenseSlotMap::get(self : DenseSlotMap[T], key : Key) -> T? {
  guard key.ver != 0U && key.idx < self.vers.length().reinterpret_as_uint() else {
    None
  }
  let idx = key.idx.reinterpret_as_int()
  if self.vers.unsafe_get(idx) == key.ver {
    Some(self.vals_arr.unsafe_get(self.pos_or_next.unsafe_get(idx)))
  } else {
    None
  }
}

///|
/// Replaces the value for a live `key` in `O(1)` time. Returns `false` if
/// absent or stale.
#owned(value)
pub fn[T] DenseSlotMap::set(
  self : DenseSlotMap[T],
  key : Key,
  value : T,
) -> Bool {
  guard key.ver != 0U && key.idx < self.vers.length().reinterpret_as_uint() else {
    false
  }
  let idx = key.idx.reinterpret_as_int()
  if self.vers.unsafe_get(idx) == key.ver {
    self.vals_arr.unsafe_set(self.pos_or_next.unsafe_get(idx), value)
    true
  } else {
    false
  }
}

///|
/// Transforms the value for a live `key` in place in a single `O(1)` lookup.
/// Returns `false` without calling `f` if `key` is absent or stale.
#locals(f)
pub fn[T] DenseSlotMap::update(
  self : DenseSlotMap[T],
  key : Key,
  f : (T) -> T raise?,
) -> Bool raise? {
  guard key.ver != 0U && key.idx < self.vers.length().reinterpret_as_uint() else {
    false
  }
  let idx = key.idx.reinterpret_as_int()
  guard self.vers.unsafe_get(idx) == key.ver else { false }
  let pos = self.pos_or_next.unsafe_get(idx)
  self.vals_arr.unsafe_set(pos, f(self.vals_arr.unsafe_get(pos)))
  true
}

///|
/// Removes and returns the value for `key` in `O(1)` time via dense swap-remove,
/// keeping remaining values tightly packed. Returns `None` if absent or stale.
pub fn[T] DenseSlotMap::remove(self : DenseSlotMap[T], key : Key) -> T? {
  guard key.ver != 0U && key.idx < self.vers.length().reinterpret_as_uint() else {
    None
  }
  let idx = key.idx.reinterpret_as_int()
  let ver = self.vers.unsafe_get(idx)
  guard ver == key.ver else { None }
  let dense_pos = self.pos_or_next.unsafe_get(idx)
  let last_pos = self.vals_arr.length() - 1
  let removed = self.vals_arr.unsafe_get(dense_pos)
  if dense_pos != last_pos {
    let moved_key = self.keys_arr.unsafe_get(last_pos)
    self.keys_arr.unsafe_set(dense_pos, moved_key)
    self.vals_arr.unsafe_set(dense_pos, self.vals_arr.unsafe_get(last_pos))
    self.pos_or_next.unsafe_set(moved_key.idx.reinterpret_as_int(), dense_pos)
  }
  ignore(self.keys_arr.pop())
  ignore(self.vals_arr.pop())
  self.vers.unsafe_set(idx, ver + 1U)
  self.pos_or_next.unsafe_set(idx, self.free_head)
  self.free_head = idx
  Some(removed)
}

///|
/// Removes all live entries in `O(n)` time and invalidates all outstanding keys.
pub fn[T] DenseSlotMap::clear(self : DenseSlotMap[T]) -> Unit {
  let vers = self.vers
  let pos_or_next = self.pos_or_next
  for key in self.keys_arr {
    let idx = key.idx.reinterpret_as_int()
    vers.unsafe_set(idx, vers.unsafe_get(idx) + 1U)
    pos_or_next.unsafe_set(idx, self.free_head)
    self.free_head = idx
  }
  self.keys_arr.clear()
  self.vals_arr.clear()
}

///|
/// Retains only live entries for which `pred(key, value)` returns `true`.
#locals(pred)
pub fn[T] DenseSlotMap::retain(
  self : DenseSlotMap[T],
  pred : (Key, T) -> Bool raise?,
) -> Unit raise? {
  let mut i = 0
  while i < self.vals_arr.length() {
    let key = self.keys_arr.unsafe_get(i)
    let val = self.vals_arr.unsafe_get(i)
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
#locals(pred)
pub fn[T] DenseSlotMap::extract_if(
  self : DenseSlotMap[T],
  pred : (Key, T) -> Bool raise?,
  dst : Array[(Key, T)],
) -> Unit raise? {
  let mut i = 0
  while i < self.vals_arr.length() {
    let key = self.keys_arr.unsafe_get(i)
    let val = self.vals_arr.unsafe_get(i)
    if pred(key, val) {
      dst.push((key, val))
      ignore(self.remove(key))
    } else {
      i += 1
    }
  }
}

///|
#inline
fn[T] dense_slot_map_append_to(
  src : DenseSlotMap[T],
  dst : Array[(Key, T)],
) -> Unit {
  let keys = src.keys_arr
  let vals = src.vals_arr
  for i in 0..<vals.length() {
    dst.push((keys.unsafe_get(i), vals.unsafe_get(i)))
  }
}

///|
/// Moves all live `(key, value)` pairs into `dst` and invalidates all
/// outstanding keys (Go-style caller-buffer reuse).
pub fn[T] DenseSlotMap::drain_into(
  self : DenseSlotMap[T],
  dst : Array[(Key, T)],
) -> Unit {
  dense_slot_map_append_to(self, dst)
  self.clear()
}

///|
/// Appends all live `(key, value)` pairs in contiguous order into `dst`
/// (Go-style caller-buffer reuse).
pub fn[T] DenseSlotMap::append_to(
  self : DenseSlotMap[T],
  dst : Array[(Key, T)],
) -> Unit {
  dense_slot_map_append_to(self, dst)
}

///|
/// Collects all live `(Key, T)` pairs into a fresh `Array[(Key, T)]`.
pub fn[T] DenseSlotMap::to_array(self : DenseSlotMap[T]) -> Array[(Key, T)] {
  let out : Array[(Key, T)] = Array(capacity=self.vals_arr.length())
  self.append_to(out)
  out
}

///|
/// Visits every live `(Key, T)` entry in contiguous memory order without
/// allocating an iterator.
#locals(f)
pub fn[T] DenseSlotMap::each(
  self : DenseSlotMap[T],
  f : (Key, T) -> Unit raise?,
) -> Unit raise? {
  let keys = self.keys_arr
  let vals = self.vals_arr
  let len = vals.length()
  for i in 0..<len {
    f(keys.unsafe_get(i), vals.unsafe_get(i))
  }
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
