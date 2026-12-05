///|
/// A growable vector storing up to 4 elements inline without allocating a
/// backing heap array, spilling seamlessly to an `Array[T]` when length > 4.
///
/// Inspired by `llvm::SmallVector<T, 4>`, `folly::small_vector`, and Rust `smallvec`.
pub struct SmallVec4[T] {
  priv mut len : Int32
  priv mut e0 : T?
  priv mut e1 : T?
  priv mut e2 : T?
  priv mut e3 : T?
  priv mut heap : Array[T]?
}

///|
/// Creates an empty `SmallVec4` stored inline with zero heap buffer allocation.
pub fn[T] SmallVec4::new() -> SmallVec4[T] {
  SmallVec4::{ len: 0, e0: None, e1: None, e2: None, e3: None, heap: None, }
}

///|
/// Creates a `SmallVec4` by copying all elements from `values`.
/// Never retains a reference to the caller's array.
pub fn[T] SmallVec4::from_array(values : Array[T]) -> SmallVec4[T] {
  let copied = values.copy()
  let n = copied.length()
  if n <= 4 {
    let v = SmallVec4::new()
    for x in copied {
      v.push(x)
    }
    v
  } else {
    SmallVec4::{
      len: n,
      e0: None,
      e1: None,
      e2: None,
      e3: None,
      heap: Some(copied),
    }
  }
}

///|
/// Creates a `SmallVec4` by collecting elements from `iter`.
pub fn[T] SmallVec4::from_iter(iter : Iter[T]) -> SmallVec4[T] {
  let v = SmallVec4::new()
  for x in iter {
    v.push(x)
  }
  v
}

///|
/// Returns the number of elements stored in this vector.
pub fn[T] SmallVec4::length(self : SmallVec4[T]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the vector contains no elements.
pub fn[T] SmallVec4::is_empty(self : SmallVec4[T]) -> Bool {
  self.len == 0
}

///|
/// Returns `true` if storage has spilled from inline slots to a heap `Array`.
pub fn[T] SmallVec4::is_spilled(self : SmallVec4[T]) -> Bool {
  self.heap is Some(_)
}

///|
fn[T] SmallVec4::get_inline(self : SmallVec4[T], index : Int32) -> T? {
  match index {
    0 => self.e0
    1 => self.e1
    2 => self.e2
    _ => self.e3
  }
}

///|
fn[T] SmallVec4::set_inline(
  self : SmallVec4[T],
  index : Int32,
  val : T?,
) -> Unit {
  match index {
    0 => self.e0 = val
    1 => self.e1 = val
    2 => self.e2 = val
    _ => self.e3 = val
  }
}

///|
fn[T] SmallVec4::spill(self : SmallVec4[T], extra : T) -> Unit {
  let arr : Array[T] = Array(capacity=8)
  if self.e0 is Some(v) {
    arr.push(v)
  }
  if self.e1 is Some(v) {
    arr.push(v)
  }
  if self.e2 is Some(v) {
    arr.push(v)
  }
  if self.e3 is Some(v) {
    arr.push(v)
  }
  arr.push(extra)
  self.e0 = None
  self.e1 = None
  self.e2 = None
  self.e3 = None
  self.heap = Some(arr)
  self.len = arr.length()
}

///|
/// Returns the element at `index`, or `None` if `index` is out of bounds.
pub fn[T] SmallVec4::get(self : SmallVec4[T], index : Int32) -> T? {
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
pub fn[T] SmallVec4::set(self : SmallVec4[T], index : Int32, value : T) -> Bool {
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
/// Appends `value` to the end of the vector, spilling to heap storage if length exceeds 4.
pub fn[T] SmallVec4::push(self : SmallVec4[T], value : T) -> Unit {
  match self.heap {
    Some(arr) => {
      arr.push(value)
      self.len += 1
    }
    None =>
      if self.len < 4 {
        self.set_inline(self.len, Some(value))
        self.len += 1
      } else {
        self.spill(value)
      }
  }
}

///|
/// Removes and returns the last element, or `None` if empty.
pub fn[T] SmallVec4::pop(self : SmallVec4[T]) -> T? {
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
pub fn[T] SmallVec4::insert(
  self : SmallVec4[T],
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
      if self.len < 4 {
        let mut i = self.len
        while i > index {
          self.set_inline(i, self.get_inline(i - 1))
          i -= 1
        }
        self.set_inline(index, Some(value))
        self.len += 1
      } else {
        let arr : Array[T] = Array(capacity=8)
        for i in 0..<4 {
          if i == index {
            arr.push(value)
          }
          if self.get_inline(i) is Some(v) {
            arr.push(v)
          }
        }
        self.e0 = None
        self.e1 = None
        self.e2 = None
        self.e3 = None
        self.heap = Some(arr)
        self.len = 5
      }
  }
  true
}

///|
/// Removes and returns the element at `index`, preserving relative order of
/// remaining elements. Returns `None` if `index` is out of bounds.
pub fn[T] SmallVec4::remove(self : SmallVec4[T], index : Int32) -> T? {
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
pub fn[T] SmallVec4::swap_remove(self : SmallVec4[T], index : Int32) -> T? {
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
pub fn[T] SmallVec4::clear(self : SmallVec4[T]) -> Unit {
  self.len = 0
  self.e0 = None
  self.e1 = None
  self.e2 = None
  self.e3 = None
  self.heap = None
}

///|
/// Shortens the vector to `new_len` elements (no-op if `new_len >= length`).
/// Negative `new_len` truncates to 0.
pub fn[T] SmallVec4::truncate(self : SmallVec4[T], new_len : Int32) -> Unit {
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
/// Moves spilled heap elements back into inline slots if `length <= 4`.
pub fn[T] SmallVec4::shrink_to_inline(self : SmallVec4[T]) -> Unit {
  if self.len <= 4 && self.heap is Some(arr) {
    for i in 0..<self.len {
      self.set_inline(i, Some(arr[i]))
    }
    self.heap = None
  }
}

///|
/// Returns a newly allocated `Array[T]` containing a copy of all elements.
pub fn[T] SmallVec4::to_array(self : SmallVec4[T]) -> Array[T] {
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
pub fn[T] SmallVec4::iter(self : SmallVec4[T]) -> Iter[T] {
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
pub fn[T] SmallVec4::each(
  self : SmallVec4[T],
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
pub impl[T : Eq] Eq for SmallVec4[T] with fn equal(self, other) {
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
