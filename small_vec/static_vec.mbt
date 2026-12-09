// SAFETY NOTE
// `buf` is an `UninitializedArray[T]` whose initialized prefix is strictly
// `[0, len)` with `0 <= len <= buf.length()`. Every read checks `index < len`
// (or loops over `0..<len`), and `try_push` writes `buf[len]` before
// incrementing `len`.

///|
/// A fixed-capacity vector that never reallocates after construction.
///
/// Backed by `UninitializedArray[T]` (matching `moonbitlang/core` `Array`,
/// C++ `boost::container::static_vector`, and Rust `arrayvec::ArrayVec`) with
/// zero `Option` wrapping or per-access tagging overhead.
///
/// # Example
/// ```mbt check
/// test {
///   let v : @small_vec.StaticVec[Int32] = StaticVec(2)
///   assert_true(v.try_push(10))
///   assert_true(v.try_push(20))
///   assert_false(v.try_push(30))
///   debug_inspect(v, content="<StaticVec: [10, 20]>")
/// }
/// ```
pub struct StaticVec[T] {
  priv buf : UninitializedArray[T]
  priv mut len : Int32
}

///|
/// Creates an empty `StaticVec` with fixed upper bound `capacity` (negative
/// values are clamped to `0`).
pub fn[T] StaticVec::StaticVec(capacity : Int32) -> StaticVec[T] {
  let cap = clamp_nonneg(capacity)
  { buf: UninitializedArray::make(cap), len: 0, }
}

///|
/// Returns the current number of elements in `O(1)` time.
#inline
pub fn[T] StaticVec::length(self : StaticVec[T]) -> Int32 {
  self.len
}

///|
/// Returns the fixed maximum capacity.
#inline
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
#inline
pub fn[T] StaticVec::is_empty(self : StaticVec[T]) -> Bool {
  self.len == 0
}

///|
/// Returns `true` if `length == capacity`.
#inline
pub fn[T] StaticVec::is_full(self : StaticVec[T]) -> Bool {
  self.len == self.buf.length()
}

///|
/// Appends `value` in `O(1)` time if space remains. Returns `false` without
/// modifying the vector when full.
#owned(value)
pub fn[T] StaticVec::try_push(self : StaticVec[T], value : T) -> Bool {
  guard self.len < self.buf.length() else { false }
  self.buf[self.len] = value
  self.len += 1
  true
}

///|
/// Removes and returns the last element in `O(1)` time, or `None` if empty.
pub fn[T] StaticVec::pop(self : StaticVec[T]) -> T? {
  guard self.len > 0 else { None }
  self.len -= 1
  Some(self.buf[self.len])
}

///|
/// Returns the element at `index` in `O(1)` time, or `None` if out of bounds.
pub fn[T] StaticVec::get(self : StaticVec[T], index : Int32) -> T? {
  guard index >= 0 && index < self.len else { None }
  Some(self.buf[index])
}

///|
/// Replaces the element at `index` with `value` in `O(1)` time.
/// Returns `false` if out of bounds.
#owned(value)
pub fn[T] StaticVec::set(self : StaticVec[T], index : Int32, value : T) -> Bool {
  guard index >= 0 && index < self.len else { false }
  self.buf[index] = value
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
  self.len = last
  Some(removed)
}

///|
/// Removes all elements in `O(1)` time while keeping the fixed backing array
/// intact.
pub fn[T] StaticVec::clear(self : StaticVec[T]) -> Unit {
  self.len = 0
}

///|
/// Retains only elements for which `pred(elem)` returns `true`, preserving
/// relative order in `O(n)` time. If `pred` raises an error, untested trailing
/// elements are shifted back cleanly so the vector stays consistent.
#locals(pred)
pub fn[T] StaticVec::retain(
  self : StaticVec[T],
  pred : (T) -> Bool raise?,
) -> Unit raise? {
  let orig_len = self.len
  let mut write = 0
  let mut cur = 0
  errdefer {
    for j in cur..<orig_len {
      self.buf[write] = self.buf[j]
      write += 1
    }
    self.len = write
  }
  for read in 0..<orig_len {
    cur = read
    let v = self.buf[read]
    if pred(v) {
      if write != read {
        self.buf[write] = v
      }
      write += 1
    }
  }
  self.len = write
}

///|
/// Removes every element for which `pred(elem)` returns `true` and appends the
/// removed elements in order into `dst` (combining Rust `extract_if` with
/// Go-style caller-buffer reuse). If `pred` raises an error, untested trailing
/// elements are shifted back cleanly so the vector stays consistent.
#locals(pred)
pub fn[T] StaticVec::extract_if(
  self : StaticVec[T],
  pred : (T) -> Bool raise?,
  dst : Array[T],
) -> Unit raise? {
  let orig_len = self.len
  let mut write = 0
  let mut cur = 0
  errdefer {
    for j in cur..<orig_len {
      self.buf[write] = self.buf[j]
      write += 1
    }
    self.len = write
  }
  for read in 0..<orig_len {
    cur = read
    let v = self.buf[read]
    if pred(v) {
      dst.push(v)
    } else {
      if write != read {
        self.buf[write] = v
      }
      write += 1
    }
  }
  self.len = write
}

///|
#inline
fn[T] static_vec_append_to(src : StaticVec[T], dst : Array[T]) -> Unit {
  for i in 0..<src.len {
    dst.push(src.buf[i])
  }
}

///|
/// Appends all elements in order into `dst` without allocating an intermediate
/// array (Go-style caller-buffer reuse).
pub fn[T] StaticVec::append_to(self : StaticVec[T], dst : Array[T]) -> Unit {
  static_vec_append_to(self, dst)
}

///|
/// Moves all elements in order into `dst` and clears this vector while keeping
/// its fixed backing array intact (Go-style caller-buffer reuse).
pub fn[T] StaticVec::drain_into(self : StaticVec[T], dst : Array[T]) -> Unit {
  static_vec_append_to(self, dst)
  self.len = 0
}

///|
/// Copies all elements into a fresh `Array[T]`.
pub fn[T] StaticVec::to_array(self : StaticVec[T]) -> Array[T] {
  let out : Array[T] = Array(capacity=self.len)
  self.append_to(out)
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
      Some(res)
    },
    size_hint=self.len,
  )
}

///|
/// Applies `f` to every element in index order.
#locals(f)
pub fn[T] StaticVec::each(
  self : StaticVec[T],
  f : (T) -> Unit raise?,
) -> Unit raise? {
  for i in 0..<self.len {
    f(self.buf[i])
  }
}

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
