///|
/// A fixed-capacity vector that never reallocates after construction.
///
/// Inspired by `boost::container::static_vector` and Rust `arrayvec::ArrayVec`.
pub struct StaticVec[T] {
  priv buf : FixedArray[T?]
  priv mut len : Int32
}

///|
/// Creates an empty `StaticVec` with fixed upper bound `capacity` (negative
/// values are clamped to 0).
pub fn[T] StaticVec::new(capacity : Int32) -> StaticVec[T] {
  let cap = if capacity < 0 { 0 } else { capacity }
  StaticVec::{ buf: FixedArray::make(cap, None), len: 0, }
}

///|
/// Returns the current number of elements.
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

///|
/// Appends `value` if space remains. Returns `false` without modifying the
/// vector when full.
pub fn[T] StaticVec::try_push(self : StaticVec[T], value : T) -> Bool {
  if self.len >= self.buf.length() {
    return false
  }
  self.buf[self.len] = Some(value)
  self.len += 1
  true
}

///|
/// Removes and returns the last element, or `None` if empty.
pub fn[T] StaticVec::pop(self : StaticVec[T]) -> T? {
  if self.len == 0 {
    return None
  }
  self.len -= 1
  let out = self.buf[self.len]
  self.buf[self.len] = None
  out
}

///|
/// Returns the element at `index`, or `None` if out of bounds.
pub fn[T] StaticVec::get(self : StaticVec[T], index : Int32) -> T? {
  if index < 0 || index >= self.len {
    return None
  }
  self.buf[index]
}

///|
/// Replaces the element at `index` with `value`. Returns `false` if out of bounds.
pub fn[T] StaticVec::set(self : StaticVec[T], index : Int32, value : T) -> Bool {
  if index < 0 || index >= self.len {
    return false
  }
  self.buf[index] = Some(value)
  true
}

///|
/// Removes and returns the element at `index` in O(1) by swapping the last
/// element into its slot.
pub fn[T] StaticVec::swap_remove(self : StaticVec[T], index : Int32) -> T? {
  if index < 0 || index >= self.len {
    return None
  }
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
/// Iterates over all elements in order.
pub fn[T] StaticVec::iter(self : StaticVec[T]) -> Iter[T] {
  let mut idx = 0
  Iter(fn() {
    if idx < self.len {
      let res = self.buf[idx]
      idx += 1
      res
    } else {
      None
    }
  })
}
