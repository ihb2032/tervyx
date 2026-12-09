// SAFETY NOTE
// When `heap` is `Some(arr)`, `arr.length() == len`; `get` and `set` check
// `0 <= index < len` before `arr.unsafe_get` / `arr.unsafe_set`. When `heap`
// is `None`, `0 <= len <= 8` and inline slots `0..<len` hold `Some(_)`.

///|
/// A growable vector storing up to 8 elements inline without allocating a
/// backing heap array, spilling seamlessly to an `Array[T]` when length > 8.
///
/// Inspired by `llvm::SmallVector<T, 8>`, `folly::small_vector`, and Rust `smallvec`.
///
/// # Example
/// ```mbt check
/// test {
///   let v = @small_vec.SmallVec8([1, 2, 3, 4, 5, 6, 7, 8])
///   assert_true(v.is_inline())
///   v.push(9)
///   assert_false(v.is_inline())
///   assert_eq(v.length(), 9)
/// }
/// ```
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
/// Creates a `SmallVec8` populated with the elements of `values`.
///
/// Stays completely inline (zero heap array allocation) when
/// `values.length() <= 8`; otherwise copies into a dedicated backing array.
#alias(from_array)
pub fn[T] SmallVec8::SmallVec8(values : ArrayView[T]) -> SmallVec8[T] {
  let n = values.length()
  if n <= 8 {
    let v = SmallVec8::{
      len: n,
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
    for i in 0..<n {
      v.set_inline(i, Some(values.unsafe_get(i)))
    }
    v
  } else {
    {
      len: n,
      e0: None,
      e1: None,
      e2: None,
      e3: None,
      e4: None,
      e5: None,
      e6: None,
      e7: None,
      heap: Some(values.to_owned()),
    }
  }
}

///|
/// Creates a `SmallVec8` by collecting elements from `iter` in `O(n)` time.
pub fn[T] SmallVec8::from_iter(iter : Iter[T]) -> SmallVec8[T] {
  let v : SmallVec8[T] = SmallVec8([])
  for x in iter {
    v.push(x)
  }
  v
}

///|
/// Returns the number of elements stored in this vector in `O(1)` time.
#inline
pub fn[T] SmallVec8::length(self : SmallVec8[T]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the vector contains no elements.
#inline
pub fn[T] SmallVec8::is_empty(self : SmallVec8[T]) -> Bool {
  self.len == 0
}

///|
/// Returns `true` if storage is currently inline (not spilled to a heap `Array`).
#inline
pub fn[T] SmallVec8::is_inline(self : SmallVec8[T]) -> Bool {
  self.heap is None
}

///|
#inline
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
#inline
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
#inline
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
#inline(never)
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
/// Returns the element at `index`, or `None` if `index` is out of bounds (`O(1)`).
pub fn[T] SmallVec8::get(self : SmallVec8[T], index : Int32) -> T? {
  guard index >= 0 && index < self.len else { None }
  match self.heap {
    Some(arr) => Some(arr.unsafe_get(index))
    None =>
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
}

///|
/// Replaces the element at `index` with `value` in `O(1)` time.
/// Returns `false` without mutating if `index` is out of bounds.
#owned(value)
pub fn[T] SmallVec8::set(self : SmallVec8[T], index : Int32, value : T) -> Bool {
  guard index >= 0 && index < self.len else { false }
  match self.heap {
    Some(arr) => arr.unsafe_set(index, value)
    None => self.set_inline(index, Some(value))
  }
  true
}

///|
/// Appends `value` to the end of the vector in amortized `O(1)` time, spilling
/// to heap storage if length exceeds 8.
#owned(value)
pub fn[T] SmallVec8::push(self : SmallVec8[T], value : T) -> Unit {
  match self.heap {
    Some(arr) => {
      arr.push(value)
      self.len += 1
    }
    None => {
      let n = self.len
      if n < 8 {
        match n {
          0 => self.e0 = Some(value)
          1 => self.e1 = Some(value)
          2 => self.e2 = Some(value)
          3 => self.e3 = Some(value)
          4 => self.e4 = Some(value)
          5 => self.e5 = Some(value)
          6 => self.e6 = Some(value)
          _ => self.e7 = Some(value)
        }
        self.len = n + 1
      } else {
        self.spill(value)
      }
    }
  }
}

///|
/// Removes and returns the last element in `O(1)` time, or `None` if empty.
pub fn[T] SmallVec8::pop(self : SmallVec8[T]) -> T? {
  guard self.len > 0 else { None }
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
/// Inserts `value` at `index` (`0 <= index <= length`) in `O(n)` time, shifting
/// subsequent elements right. Returns `false` if `index` is out of bounds.
#owned(value)
pub fn[T] SmallVec8::insert(
  self : SmallVec8[T],
  index : Int32,
  value : T,
) -> Bool {
  guard index >= 0 && index <= self.len else { false }
  guard index < self.len else {
    self.push(value)
    true
  }
  match self.heap {
    Some(arr) => {
      arr.insert(index, value)
      self.len += 1
    }
    None =>
      if self.len < 8 {
        for i in self.len>..index {
          self.set_inline(i + 1, self.get_inline(i))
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
/// Removes and returns the element at `index` in `O(n)` time, preserving the
/// relative order of remaining elements. Returns `None` if out of bounds.
pub fn[T] SmallVec8::remove(self : SmallVec8[T], index : Int32) -> T? {
  guard index >= 0 && index < self.len else { None }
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
/// Removes and returns the element at `index` in `O(1)` time by swapping the
/// last element into its slot. Returns `None` if `index` is out of bounds.
pub fn[T] SmallVec8::swap_remove(self : SmallVec8[T], index : Int32) -> T? {
  guard index >= 0 && index < self.len else { None }
  let last = self.len - 1
  guard index != last else { self.pop() }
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
/// Negative `new_len` truncates to `0`.
pub fn[T] SmallVec8::truncate(self : SmallVec8[T], new_len : Int32) -> Unit {
  let target = clamp_nonneg(new_len)
  guard target < self.len else { () }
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
/// Retains only elements for which `pred(elem)` returns `true`, preserving
/// relative order in `O(n)` time. If `pred` raises an error, untested trailing
/// elements are shifted back cleanly so the vector stays consistent.
#locals(pred)
pub fn[T] SmallVec8::retain(
  self : SmallVec8[T],
  pred : (T) -> Bool raise?,
) -> Unit raise? {
  let orig_len = self.len
  match self.heap {
    Some(arr) => {
      let mut write = 0
      let mut cur = 0
      errdefer {
        for j in cur..<orig_len {
          arr[write] = arr[j]
          write += 1
        }
        arr.truncate(write)
        self.len = write
      }
      for read in 0..<orig_len {
        cur = read
        let v = arr[read]
        if pred(v) {
          if write != read {
            arr[write] = v
          }
          write += 1
        }
      }
      arr.truncate(write)
      self.len = write
    }
    None => {
      let mut write = 0
      let mut cur = 0
      errdefer {
        for j in cur..<orig_len {
          self.set_inline(write, self.get_inline(j))
          write += 1
        }
        for i in write..<orig_len {
          self.set_inline(i, None)
        }
        self.len = write
      }
      for read in 0..<orig_len {
        cur = read
        if self.get_inline(read) is Some(v) && pred(v) {
          if write != read {
            self.set_inline(write, Some(v))
          }
          write += 1
        }
      }
      for i in write..<orig_len {
        self.set_inline(i, None)
      }
      self.len = write
    }
  }
}

///|
/// Removes every element for which `pred(elem)` returns `true` and appends the
/// removed elements in order into `dst` (combining Rust `extract_if` with
/// Go-style caller-buffer reuse). If `pred` raises an error, untested trailing
/// elements are shifted back cleanly so the vector stays consistent.
#locals(pred)
pub fn[T] SmallVec8::extract_if(
  self : SmallVec8[T],
  pred : (T) -> Bool raise?,
  dst : Array[T],
) -> Unit raise? {
  let orig_len = self.len
  match self.heap {
    Some(arr) => {
      let mut write = 0
      let mut cur = 0
      errdefer {
        for j in cur..<orig_len {
          arr[write] = arr[j]
          write += 1
        }
        arr.truncate(write)
        self.len = write
      }
      for read in 0..<orig_len {
        cur = read
        let v = arr[read]
        if pred(v) {
          dst.push(v)
        } else {
          if write != read {
            arr[write] = v
          }
          write += 1
        }
      }
      arr.truncate(write)
      self.len = write
    }
    None => {
      let mut write = 0
      let mut cur = 0
      errdefer {
        for j in cur..<orig_len {
          self.set_inline(write, self.get_inline(j))
          write += 1
        }
        for i in write..<orig_len {
          self.set_inline(i, None)
        }
        self.len = write
      }
      for read in 0..<orig_len {
        cur = read
        if self.get_inline(read) is Some(v) {
          if pred(v) {
            dst.push(v)
          } else {
            if write != read {
              self.set_inline(write, Some(v))
            }
            write += 1
          }
        }
      }
      for i in write..<orig_len {
        self.set_inline(i, None)
      }
      self.len = write
    }
  }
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
fn[T] small_vec8_append_to(src : SmallVec8[T], dst : Array[T]) -> Unit {
  match src.heap {
    Some(arr) =>
      for x in arr {
        dst.push(x)
      }
    None =>
      for i in 0..<src.len {
        if src.get_inline(i) is Some(v) {
          dst.push(v)
        }
      }
  }
}

///|
/// Appends all elements in order into `dst` without allocating an intermediate
/// array (Go-style caller-buffer reuse).
pub fn[T] SmallVec8::append_to(self : SmallVec8[T], dst : Array[T]) -> Unit {
  small_vec8_append_to(self, dst)
}

///|
/// Moves all elements in order into `dst` and resets this vector to empty
/// inline mode (Go-style caller-buffer reuse).
pub fn[T] SmallVec8::drain_into(self : SmallVec8[T], dst : Array[T]) -> Unit {
  small_vec8_append_to(self, dst)
  self.clear()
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
/// Returns an iterator yielding all elements in index order.
pub fn[T] SmallVec8::iter(self : SmallVec8[T]) -> Iter[T] {
  let mut idx = 0
  Iter(
    fn() {
      guard idx < self.len else { None }
      let res = self.get(idx)
      idx += 1
      res
    },
    size_hint=self.len,
  )
}

///|
/// Applies `f` to every element in index order.
#locals(f)
pub fn[T] SmallVec8::each(
  self : SmallVec8[T],
  f : (T) -> Unit raise?,
) -> Unit raise? {
  match self.heap {
    Some(arr) =>
      for i in 0..<arr.length() {
        f(arr.unsafe_get(i))
      }
    None =>
      for i in 0..<self.len {
        if self.get_inline(i) is Some(v) {
          f(v)
        }
      }
  }
}

///|
pub impl[T] Default for SmallVec8[T] with fn default() {
  SmallVec8([])
}

///|
pub impl[T : Eq] Eq for SmallVec8[T] with fn equal(self, other) {
  guard self.len == other.len else { false }
  for i in 0..<self.len {
    guard self.get(i) == other.get(i) else { return false }
  }
  true
}

///|
pub impl[T : @debug.Debug] @debug.Debug for SmallVec8[T] with fn to_repr(self) {
  @debug.Repr::opaque_("SmallVec8", Repr(self.to_array()))
}
