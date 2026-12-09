///|
/// High-performance open-addressed SwissTable hash set backed by `FlatHashMap`.
///
/// Note: Elements must satisfy consistent `Eq` and `Hash` (`a == b` implies
/// `a.hash() == b.hash()`). Floating-point `NaN` values violate reflexivity
/// and should not be used as elements.
///
/// # Example
/// ```mbt check
/// test {
///   let s = @flat_map.FlatHashSet([1, 2, 3, 2])
///   assert_eq(s.length(), 3)
///   assert_true(s.contains(2))
///   assert_false(s.insert(2))
/// }
/// ```
pub struct FlatHashSet[K] {
  // Kept `mut` so `moonc-prove` skips emitting a Why3 record referencing the
  // mutable `FlatHashMap` struct.
  priv mut inner : FlatHashMap[K, Unit]
}

///|
/// Creates a `FlatHashSet` populated from `values`, optionally pre-allocating
/// bucket capacity for at least `capacity` elements without reallocating.
#alias(from_array)
pub fn[K : Hash + Eq] FlatHashSet::FlatHashSet(
  values : ArrayView[K],
  capacity~ : Int32 = 0,
) -> FlatHashSet[K] {
  let set = FlatHashSet::{
    inner: FlatHashMap::empty(capacity=max_cap(values.length(), capacity)),
  }
  for x in values {
    ignore(set.insert(x))
  }
  set
}

///|
/// Creates a `FlatHashSet` by collecting elements from `iter`.
pub fn[K : Hash + Eq] FlatHashSet::from_iter(iter : Iter[K]) -> FlatHashSet[K] {
  let set = FlatHashSet::{ inner: FlatHashMap::empty(), }
  for x in iter {
    ignore(set.insert(x))
  }
  set
}

///|
/// Returns the number of elements in the set in `O(1)` time.
#inline
pub fn[K] FlatHashSet::length(self : FlatHashSet[K]) -> Int32 {
  self.inner.length()
}

///|
/// Returns `true` if the set contains no elements.
#inline
pub fn[K] FlatHashSet::is_empty(self : FlatHashSet[K]) -> Bool {
  self.inner.is_empty()
}

///|
/// Returns the allocated bucket capacity.
#inline
pub fn[K] FlatHashSet::capacity(self : FlatHashSet[K]) -> Int32 {
  self.inner.capacity()
}

///|
/// Returns `true` if `key` is present in the set in expected `O(1)` time.
pub fn[K : Hash + Eq] FlatHashSet::contains(
  self : FlatHashSet[K],
  key : K,
) -> Bool {
  self.inner.contains(key)
}

///|
/// Inserts `key` into the set in amortized `O(1)` time. Returns `true` if `key`
/// was newly added.
#owned(key)
pub fn[K : Hash + Eq] FlatHashSet::insert(
  self : FlatHashSet[K],
  key : K,
) -> Bool {
  let inner = self.inner
  let h = hash_key(key)
  if inner.cap == 0 {
    inner.insert_prepared(h, 0, key, ())
    return true
  }
  let pos = inner.find_or_prepare_insert(key, h)
  guard pos < 0 else { false }
  inner.insert_prepared(h, -(pos + 1), key, ())
  true
}

///|
/// Removes `key` from the set in expected `O(1)` time. Returns `true` if `key`
/// was present.
pub fn[K : Hash + Eq] FlatHashSet::remove(
  self : FlatHashSet[K],
  key : K,
) -> Bool {
  self.inner.remove(key) is Some(_)
}

///|
/// Removes all elements while keeping allocated capacity.
pub fn[K] FlatHashSet::clear(self : FlatHashSet[K]) -> Unit {
  if self.inner.cap == 0 {
    self.inner = FlatHashMap::empty()
  } else {
    self.inner.clear()
  }
}

///|
/// Reserves space for at least `additional` more elements.
pub fn[K : Hash] FlatHashSet::reserve(
  self : FlatHashSet[K],
  additional : Int32,
) -> Unit {
  self.inner.reserve(additional)
}

///|
/// Shrinks backing storage to the smallest power-of-two capacity that fits
/// current elements (or `0` if empty).
pub fn[K : Hash] FlatHashSet::shrink_to_fit(self : FlatHashSet[K]) -> Unit {
  self.inner.shrink_to_fit()
}

///|
/// Removes every element for which `pred(key)` returns `true` and appends the
/// removed elements into `dst` (combining Rust `extract_if` with Go-style
/// caller-buffer reuse).
#locals(pred)
pub fn[K] FlatHashSet::extract_if(
  self : FlatHashSet[K],
  pred : (K) -> Bool raise?,
  dst : Array[K],
) -> Unit raise? {
  let mut i = 0
  while i < self.inner.cap {
    if (self.inner.ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = self.inner.keys_buf[i]
      let v0 = self.inner.ver
      if pred(k) && self.inner.ver == v0 {
        dst.push(k)
        self.inner.erase_slot(i)
      }
    }
    i += 1
  }
}

///|
/// Retains only elements satisfying `pred`.
pub fn[K] FlatHashSet::retain(
  self : FlatHashSet[K],
  pred : (K) -> Bool raise?,
) -> Unit raise? {
  self.inner.retain((k, _) => pred(k))
}

///|
/// Returns a new set containing all elements present in either `self` or
/// `other`.
pub fn[K : Hash + Eq] FlatHashSet::union(
  self : FlatHashSet[K],
  other : FlatHashSet[K],
) -> FlatHashSet[K] {
  let out : FlatHashSet[K] = FlatHashSet(
    [],
    capacity=swiss_reserve_target(self.length(), other.length()),
  )
  for k in self.iter() {
    ignore(out.insert(k))
  }
  for k in other.iter() {
    ignore(out.insert(k))
  }
  out
}

///|
/// Returns a new set containing elements present in both `self` and `other`.
pub fn[K : Hash + Eq] FlatHashSet::intersection(
  self : FlatHashSet[K],
  other : FlatHashSet[K],
) -> FlatHashSet[K] {
  let (small, large) = if self.length() <= other.length() {
    (self, other)
  } else {
    (other, self)
  }
  let out : FlatHashSet[K] = FlatHashSet([])
  for k in small.iter() {
    if large.contains(k) {
      ignore(out.insert(k))
    }
  }
  out
}

///|
/// Returns a new set containing elements in `self` that are not in `other`.
pub fn[K : Hash + Eq] FlatHashSet::difference(
  self : FlatHashSet[K],
  other : FlatHashSet[K],
) -> FlatHashSet[K] {
  let out : FlatHashSet[K] = FlatHashSet([])
  for k in self.iter() {
    if !other.contains(k) {
      ignore(out.insert(k))
    }
  }
  out
}

///|
/// Returns `true` if every element of `self` is also in `other`.
pub fn[K : Hash + Eq] FlatHashSet::is_subset(
  self : FlatHashSet[K],
  other : FlatHashSet[K],
) -> Bool {
  guard self.length() <= other.length() else { false }
  for k in self.iter() {
    guard other.contains(k) else { return false }
  }
  true
}

///|
/// Returns `true` if `self` and `other` share no common elements.
pub fn[K : Hash + Eq] FlatHashSet::is_disjoint(
  self : FlatHashSet[K],
  other : FlatHashSet[K],
) -> Bool {
  let (small, large) = if self.length() <= other.length() {
    (self, other)
  } else {
    (other, self)
  }
  for k in small.iter() {
    guard !large.contains(k) else { return false }
  }
  true
}

///|
/// Visits every element in bucket order without allocating an iterator.
#locals(f)
pub fn[K] FlatHashSet::each(
  self : FlatHashSet[K],
  f : (K) -> Unit raise?,
) -> Unit raise? {
  let ctrl = self.inner.ctrl
  let keys = self.inner.keys_buf
  let cap = self.inner.cap
  for i in 0..<cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      f(keys[i])
    }
  }
}

///|
/// Iterates over all elements in bucket order.
pub fn[K] FlatHashSet::iter(self : FlatHashSet[K]) -> Iter[K] {
  self.inner.keys()
}

///|
fn[K] flat_hash_set_append_to(src : FlatHashSet[K], dst : Array[K]) -> Unit {
  guard src.inner.len > 0 else { return }
  dst.reserve_capacity(dst.length() + src.inner.len)
  let ctrl = src.inner.ctrl
  let keys = src.inner.keys_buf
  for i in 0..<src.inner.cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      dst.push(keys[i])
    }
  }
}

///|
/// Appends all elements into `dst` without allocating an intermediate array
/// (Go-style caller-buffer reuse).
pub fn[K] FlatHashSet::append_to(self : FlatHashSet[K], dst : Array[K]) -> Unit {
  flat_hash_set_append_to(self, dst)
}

///|
/// Moves all elements into `dst` and clears the set while retaining allocated
/// buckets.
pub fn[K] FlatHashSet::drain_into(
  self : FlatHashSet[K],
  dst : Array[K],
) -> Unit {
  flat_hash_set_append_to(self, dst)
  self.clear()
}

///|
/// Collects all elements into a fresh `Array[K]`.
pub fn[K] FlatHashSet::to_array(self : FlatHashSet[K]) -> Array[K] {
  let out : Array[K] = Array(capacity=self.length())
  self.append_to(out)
  out
}

///|
pub impl[K] Default for FlatHashSet[K] with fn default() {
  { inner: FlatHashMap::empty(), }
}

///|
pub impl[K : Hash + Eq] Eq for FlatHashSet[K] with fn equal(self, other) {
  self.inner == other.inner
}

///|
pub impl[K : @debug.Debug] @debug.Debug for FlatHashSet[K] with fn to_repr(self) {
  @debug.Repr::opaque_("FlatHashSet", Repr(self.to_array()))
}
