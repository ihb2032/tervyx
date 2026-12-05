///|
/// A growable vector storing up to 8 elements inline without allocating a
/// backing heap array, spilling seamlessly to an `Array[T]` when length > 8.
///
/// Inspired by `llvm::SmallVector<T, 8>`, `folly::small_vector`, and Rust `smallvec`.
pub struct SmallVec8[T] {
  priv mut len : Int32
  priv mut e0 : T?
  priv mut e1 : T?
  priv mut e2 : T?
  priv mut e3 : T?
  priv mut e4 : T?
  priv mut e5 : T?
  priv mut e6 : T?
  priv mut e7 : T?
  priv mut heap : Array[T]?
}

///|
/// Creates an empty `SmallVec8` stored inline with zero heap buffer allocation.
pub fn[T] SmallVec8::new() -> SmallVec8[T] {
  SmallVec8::{
    len: 0,
    e0: None,
    e1: None,
    e2: None,
    e3: None,
    e4: None,
    e5: None,
    e6: None,
    e7: None,
    heap: None,
  }
}

///|
/// Creates a `SmallVec8` by copying all elements from `values`.
/// Never retains a reference to the caller's array.
pub fn[T] SmallVec8::from_array(values : Array[T]) -> SmallVec8[T] {
  let copied = values.copy()
  let n = copied.length()
  if n <= 8 {
    let v = SmallVec8::new()
    for x in copied {
      v.push(x)
    }
    v
  } else {
    SmallVec8::{
      len: n,
      e0: None,
      e1: None,
      e2: None,
      e3: None,
      e4: None,
      e5: None,
      e6: None,
      e7: None,
      heap: Some(copied),
    }
  }
}

///|
/// Creates a `SmallVec8` by collecting elements from `iter`.
pub fn[T] SmallVec8::from_iter(iter : Iter[T]) -> SmallVec8[T] {
  let v = SmallVec8::new()
  for x in iter {
    v.push(x)
  }
  v
}

///|
/// Returns the number of elements stored in this vector.
pub fn[T] SmallVec8::length(self : SmallVec8[T]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the vector contains no elements.
pub fn[T] SmallVec8::is_empty(self : SmallVec8[T]) -> Bool {
  self.len == 0
}

///|
/// Returns `true` if storage has spilled from inline slots to a heap `Array`.
pub fn[T] SmallVec8::is_spilled(self : SmallVec8[T]) -> Bool {
  self.heap is Some(_)
}

///|
fn[T] SmallVec8::get_inline(self : SmallVec8[T], index : Int32) -> T? {
  match index {
    0 => self.e0
    1 => self.e1
    2 => self.e2
    3 => self.e3
    4 => self.e4
    5 => self.e5
    6 => self.e6
    _ => self.e7
  }
}

///|
fn[T] SmallVec8::set_inline(
  self : SmallVec8[T],
  index : Int32,
  val : T?,
) -> Unit {
  match index {
    0 => self.e0 = val
    1 => self.e1 = val
    2 => self.e2 = val
    3 => self.e3 = val
    4 => self.e4 = val
    5 => self.e5 = val
    6 => self.e6 = val
    _ => self.e7 = val
  }
}

///|
fn[T] SmallVec8::clear_inline_slots(self : SmallVec8[T]) -> Unit {
  self.e0 = None
  self.e1 = None
  self.e2 = None
  self.e3 = None
  self.e4 = None
  self.e5 = None
  self.e6 = None
  self.e7 = None
}

///|
fn[T] SmallVec8::spill(self : SmallVec8[T], extra : T) -> Unit {
  let arr : Array[T] = Array(capacity=16)
  for i in 0..<8 {
    if self.get_inline(i) is Some(v) {
      arr.push(v)
    }
  }
  arr.push(extra)
  self.clear_inline_slots()
  self.heap = Some(arr)
  self.len = arr.length()
}

///|
/// Returns the element at `index`, or `None` if `index` is out of bounds.
pub fn[T] SmallVec8::get(self : SmallVec8[T], index : Int32) -> T? {
  if index < 0 || index >= self.len {
    return None
  }
  match self.heap {
    Some(arr) => Some(arr[index])
    None => self.get_inline(index)
  }
}

///|
/// Replaces the element at `index` with `value`. Returns `false` if out of bounds.
pub fn[T] SmallVec8::set(self : SmallVec8[T], index : Int32, value : T) -> Bool {
  if index < 0 || index >= self.len {
    return false
  }
  match self.heap {
    Some(arr) => arr[index] = value
    None => self.set_inline(index, Some(value))
  }
  true
}

///|
/// Appends `value` to the end of the vector, spilling to heap storage if length exceeds 8.
pub fn[T] SmallVec8::push(self : SmallVec8[T], value : T) -> Unit {
  match self.heap {
    Some(arr) => {
      arr.push(value)
      self.len += 1
    }
    None =>
      if self.len < 8 {
        self.set_inline(self.len, Some(value))
        self.len += 1
      } else {
        self.spill(value)
      }
  }
}

///|
/// Removes and returns the last element, or `None` if empty.
pub fn[T] SmallVec8::pop(self : SmallVec8[T]) -> T? {
  if self.len == 0 {
    return None
  }
  self.len -= 1
  match self.heap {
    Some(arr) => arr.pop()
    None => {
      let out = self.get_inline(self.len)
      self.set_inline(self.len, None)
      out
    }
  }
}

///|
/// Inserts `value` at `index` (`0 <= index <= length`), shifting later elements right.
/// Returns `false` if `index` is out of bounds.
pub fn[T] SmallVec8::insert(
  self : SmallVec8[T],
  index : Int32,
  value : T,
) -> Bool {
  if index < 0 || index > self.len {
    return false
  }
  if index == self.len {
    self.push(value)
    return true
  }
  match self.heap {
    Some(arr) => {
      arr.insert(index, value)
      self.len += 1
    }
    None =>
      if self.len < 8 {
        let mut i = self.len
        while i > index {
          self.set_inline(i, self.get_inline(i - 1))
          i -= 1
        }
        self.set_inline(index, Some(value))
        self.len += 1
      } else {
        let arr : Array[T] = Array(capacity=16)
        for i in 0..<8 {
          if i == index {
            arr.push(value)
          }
          if self.get_inline(i) is Some(v) {
            arr.push(v)
          }
        }
        self.clear_inline_slots()
        self.heap = Some(arr)
        self.len = 9
      }
  }
  true
}

///|
/// Removes and returns the element at `index`, preserving relative order.
/// Returns `None` if `index` is out of bounds.
pub fn[T] SmallVec8::remove(self : SmallVec8[T], index : Int32) -> T? {
  if index < 0 || index >= self.len {
    return None
  }
  match self.heap {
    Some(arr) => {
      self.len -= 1
      Some(arr.remove(index))
    }
    None => {
      let removed = self.get_inline(index)
      let last = self.len - 1
      for i in index..<last {
        self.set_inline(i, self.get_inline(i + 1))
      }
      self.set_inline(last, None)
      self.len = last
      removed
    }
  }
}

///|
/// Removes and returns the element at `index` in O(1) by swapping the last
/// element into its slot. Returns `None` if `index` is out of bounds.
pub fn[T] SmallVec8::swap_remove(self : SmallVec8[T], index : Int32) -> T? {
  if index < 0 || index >= self.len {
    return None
  }
  let last = self.len - 1
  if index == last {
    return self.pop()
  }
  match self.heap {
    Some(arr) => {
      let removed = arr[index]
      if arr.pop() is Some(tail) {
        arr[index] = tail
      }
      self.len = last
      Some(removed)
    }
    None => {
      let removed = self.get_inline(index)
      self.set_inline(index, self.get_inline(last))
      self.set_inline(last, None)
      self.len = last
      removed
    }
  }
}

///|
/// Removes all elements, resetting storage back to empty inline mode.
pub fn[T] SmallVec8::clear(self : SmallVec8[T]) -> Unit {
  self.len = 0
  self.clear_inline_slots()
  self.heap = None
}

///|
/// Shortens the vector to `new_len` elements (no-op if `new_len >= length`).
pub fn[T] SmallVec8::truncate(self : SmallVec8[T], new_len : Int32) -> Unit {
  let target = if new_len < 0 { 0 } else { new_len }
  if target >= self.len {
    return
  }
  match self.heap {
    Some(arr) => arr.truncate(target)
    None =>
      for i in target..<self.len {
        self.set_inline(i, None)
      }
  }
  self.len = target
}

///|
/// Moves spilled heap elements back into inline slots if `length <= 8`.
pub fn[T] SmallVec8::shrink_to_inline(self : SmallVec8[T]) -> Unit {
  if self.len <= 8 && self.heap is Some(arr) {
    for i in 0..<self.len {
      self.set_inline(i, Some(arr[i]))
    }
    self.heap = None
  }
}

///|
/// Returns a newly allocated `Array[T]` containing a copy of all elements.
pub fn[T] SmallVec8::to_array(self : SmallVec8[T]) -> Array[T] {
  match self.heap {
    Some(arr) => arr.copy()
    None => {
      let out : Array[T] = Array(capacity=self.len)
      for i in 0..<self.len {
        if self.get_inline(i) is Some(v) {
          out.push(v)
        }
      }
      out
    }
  }
}

///|
/// Iterates over all elements in order.
pub fn[T] SmallVec8::iter(self : SmallVec8[T]) -> Iter[T] {
  let mut idx = 0
  Iter(fn() {
    if idx < self.len {
      let res = self.get(idx)
      idx += 1
      res
    } else {
      None
    }
  })
}

///|
/// Applies `f` to every element in order.
pub fn[T] SmallVec8::each(
  self : SmallVec8[T],
  f : (T) -> Unit raise?,
) -> Unit raise? {
  match self.heap {
    Some(arr) => arr.each(f)
    None =>
      for i in 0..<self.len {
        if self.get_inline(i) is Some(v) {
          f(v)
        }
      }
  }
}

///|
pub impl[T : Eq] Eq for SmallVec8[T] with fn equal(self, other) {
  if self.len != other.len {
    return false
  }
  for i in 0..<self.len {
    if self.get(i) != other.get(i) {
      return false
    }
  }
  true
}
