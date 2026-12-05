// ── Types & Construction ──────────────────────────────────────────────

///|
/// A fixed-capacity vector that never reallocates after construction.
///
/// Inspired by `boost::container::static_vector` and Rust `arrayvec::ArrayVec`.
///
/// # Example
/// ```mbt check
/// test {
///   let v : @small_vec.StaticVec[Int32] = @small_vec.StaticVec(2)
///   assert_true(v.try_push(10))
///   assert_true(v.try_push(20))
///   assert_false(v.try_push(30))
///   debug_inspect(v, content="<StaticVec: [10, 20]>")
/// }
/// ```
pub struct StaticVec[T] {
  priv buf : FixedArray[T?]
  priv mut len : Int32
}

///|
/// Creates an empty `StaticVec` with fixed upper bound `capacity` (negative
/// values are clamped to `0`).
pub fn[T] StaticVec::StaticVec(capacity : Int32) -> StaticVec[T] {
  let cap = if capacity < 0 { 0 } else { capacity }
  StaticVec::{ buf: FixedArray::make(cap, None), len: 0, }
}

// ── Inspection ────────────────────────────────────────────────────────

///|
/// Returns the current number of elements in `O(1)` time.
pub fn[T] StaticVec::length(self : StaticVec[T]) -> Int32 {
  self.len
}

///|
/// Returns the fixed maximum capacity.
pub fn[T] StaticVec::capacity(self : StaticVec[T]) -> Int32 {
  self.buf.length()
}

///|
/// Returns the number of elements that can still be pushed before reaching capacity.
pub fn[T] StaticVec::remaining_capacity(self : StaticVec[T]) -> Int32 {
  self.buf.length() - self.len
}

///|
/// Returns `true` if `length == 0`.
pub fn[T] StaticVec::is_empty(self : StaticVec[T]) -> Bool {
  self.len == 0
}

///|
/// Returns `true` if `length == capacity`.
pub fn[T] StaticVec::is_full(self : StaticVec[T]) -> Bool {
  self.len == self.buf.length()
}

// ── Access & Mutation ─────────────────────────────────────────────────

///|
/// Appends `value` in `O(1)` time if space remains. Returns `false` without
/// modifying the vector when full.
pub fn[T] StaticVec::try_push(self : StaticVec[T], value : T) -> Bool {
  guard self.len < self.buf.length() else { false }
  self.buf[self.len] = Some(value)
  self.len += 1
  true
}

///|
/// Removes and returns the last element in `O(1)` time, or `None` if empty.
pub fn[T] StaticVec::pop(self : StaticVec[T]) -> T? {
  guard self.len > 0 else { None }
  self.len -= 1
  let out = self.buf[self.len]
  self.buf[self.len] = None
  out
}

///|
/// Returns the element at `index` in `O(1)` time, or `None` if out of bounds.
pub fn[T] StaticVec::get(self : StaticVec[T], index : Int32) -> T? {
  guard index >= 0 && index < self.len else { None }
  self.buf[index]
}

///|
/// Replaces the element at `index` with `value` in `O(1)` time.
/// Returns `false` if out of bounds.
pub fn[T] StaticVec::set(self : StaticVec[T], index : Int32, value : T) -> Bool {
  guard index >= 0 && index < self.len else { false }
  self.buf[index] = Some(value)
  true
}

///|
/// Removes and returns the element at `index` in `O(1)` time by swapping the
/// last element into its slot. Returns `None` if out of bounds.
pub fn[T] StaticVec::swap_remove(self : StaticVec[T], index : Int32) -> T? {
  guard index >= 0 && index < self.len else { None }
  let last = self.len - 1
  let removed = self.buf[index]
  if index != last {
    self.buf[index] = self.buf[last]
  }
  self.buf[last] = None
  self.len = last
  removed
}

///|
/// Removes all elements while keeping the fixed backing array intact.
pub fn[T] StaticVec::clear(self : StaticVec[T]) -> Unit {
  for i in 0..<self.len {
    self.buf[i] = None
  }
  self.len = 0
}

///|
/// Retains only elements for which `pred(elem)` returns `true`, preserving
/// relative order in `O(n)` time.
pub fn[T] StaticVec::retain(
  self : StaticVec[T],
  pred : (T) -> Bool raise?,
) -> Unit raise? {
  let mut write = 0
  for read in 0..<self.len {
    if self.buf[read] is Some(v) && pred(v) {
      if write != read {
        self.buf[write] = Some(v)
      }
      write += 1
    }
  }
  for i in write..<self.len {
    self.buf[i] = None
  }
  self.len = write
}

// ── Conversion & Iteration ────────────────────────────────────────────

///|
/// Appends all elements in order into `dst` without allocating an intermediate
/// array (Go-style caller-buffer reuse).
pub fn[T] StaticVec::append_to(self : StaticVec[T], dst : Array[T]) -> Unit {
  for i in 0..<self.len {
    if self.buf[i] is Some(v) {
      dst.push(v)
    }
  }
}

///|
/// Moves all elements in order into `dst` and clears this vector while keeping
/// its fixed backing array intact (Go-style caller-buffer reuse).
pub fn[T] StaticVec::drain_into(self : StaticVec[T], dst : Array[T]) -> Unit {
  for i in 0..<self.len {
    if self.buf[i] is Some(v) {
      dst.push(v)
      self.buf[i] = None
    }
  }
  self.len = 0
}

///|
/// Copies all elements into a fresh `Array[T]`.
pub fn[T] StaticVec::to_array(self : StaticVec[T]) -> Array[T] {
  let out : Array[T] = Array(capacity=self.len)
  for i in 0..<self.len {
    if self.buf[i] is Some(v) {
      out.push(v)
    }
  }
  out
}

///|
/// Returns an iterator yielding all elements in index order.
pub fn[T] StaticVec::iter(self : StaticVec[T]) -> Iter[T] {
  let mut idx = 0
  Iter(
    fn() {
      guard idx < self.len else { None }
      let res = self.buf[idx]
      idx += 1
      res
    },
    size_hint=self.len,
  )
}

///|
/// Applies `f` to every element in index order.
pub fn[T] StaticVec::each(
  self : StaticVec[T],
  f : (T) -> Unit raise?,
) -> Unit raise? {
  for i in 0..<self.len {
    if self.buf[i] is Some(v) {
      f(v)
    }
  }
}

// ── Trait Implementations ─────────────────────────────────────────────

///|
pub impl[T : Eq] Eq for StaticVec[T] with fn equal(self, other) {
  guard self.len == other.len else { false }
  for i in 0..<self.len {
    guard self.buf[i] == other.buf[i] else { return false }
  }
  true
}

///|
pub impl[T : @debug.Debug] @debug.Debug for StaticVec[T] with fn to_repr(self) {
  @debug.Repr::opaque_("StaticVec", Repr(self.to_array()))
}
