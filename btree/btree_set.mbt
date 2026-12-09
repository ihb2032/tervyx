///|
/// Cache-friendly ordered set backed by `BTreeMap[K, Unit]`.
///
/// Note: Elements must define a consistent total order under `Compare`.
/// Floating-point `NaN` values violate total ordering and should not be used
/// as elements.
///
/// # Example
/// ```mbt check
/// test {
///   let s = @btree.BTreeSet([3, 1, 2, 1])
///   debug_inspect(s, content="<BTreeSet: [1, 2, 3]>")
///   debug_inspect(s.min(), content="Some(1)")
/// }
/// ```
pub struct BTreeSet[K] {
  // Kept `mut` so `moonc-prove` skips emitting a Why3 record referencing the
  // mutable `BTreeMap` struct.
  priv mut inner : BTreeMap[K, Unit]
}

///|
/// Creates a `BTreeSet` populated from `values`.
#alias(from_array)
pub fn[K : Compare] BTreeSet::BTreeSet(values : ArrayView[K]) -> BTreeSet[K] {
  let set = BTreeSet::{ inner: BTreeMap::empty(), }
  for x in values {
    ignore(set.insert(x))
  }
  set
}

///|
/// Creates a `BTreeSet` by collecting elements from `iter`.
pub fn[K : Compare] BTreeSet::from_iter(iter : Iter[K]) -> BTreeSet[K] {
  let set = BTreeSet::{ inner: BTreeMap::empty(), }
  for x in iter {
    ignore(set.insert(x))
  }
  set
}

///|
/// Returns the number of elements in the set in `O(1)` time.
#inline
pub fn[K] BTreeSet::length(self : BTreeSet[K]) -> Int32 {
  self.inner.length()
}

///|
/// Returns `true` if the set is empty.
#inline
pub fn[K] BTreeSet::is_empty(self : BTreeSet[K]) -> Bool {
  self.inner.is_empty()
}

///|
/// Returns `true` if `key` is present (`O(log n)`).
pub fn[K : Compare] BTreeSet::contains(self : BTreeSet[K], key : K) -> Bool {
  self.inner.contains(key)
}

///|
/// Inserts `key` into the set in `O(log n)` time. Returns `true` if `key` was
/// newly inserted.
#owned(key)
pub fn[K : Compare] BTreeSet::insert(self : BTreeSet[K], key : K) -> Bool {
  self.inner.set(key, ()) is None
}

///|
/// Removes `key` from the set in `O(log n)` time. Returns `true` if `key` was
/// present.
pub fn[K : Compare] BTreeSet::remove(self : BTreeSet[K], key : K) -> Bool {
  self.inner.remove(key) is Some(_)
}

///|
/// Returns the smallest element in `O(log n)` time, or `None` if empty.
pub fn[K] BTreeSet::min(self : BTreeSet[K]) -> K? {
  self.inner.min().map(pair => pair.0)
}

///|
/// Returns the largest element in `O(log n)` time, or `None` if empty.
pub fn[K] BTreeSet::max(self : BTreeSet[K]) -> K? {
  self.inner.max().map(pair => pair.0)
}

///|
/// Removes and returns the smallest element in `O(log n)` time, or `None` if
/// empty.
pub fn[K] BTreeSet::pop_min(self : BTreeSet[K]) -> K? {
  self.inner.pop_min().map(pair => pair.0)
}

///|
/// Removes and returns the largest element in `O(log n)` time, or `None` if
/// empty.
pub fn[K] BTreeSet::pop_max(self : BTreeSet[K]) -> K? {
  self.inner.pop_max().map(pair => pair.0)
}

///|
/// Lazily iterates over all elements `k` with `lo <= k <= hi` in ascending
/// order.
pub fn[K : Compare] BTreeSet::range(
  self : BTreeSet[K],
  lo : K,
  hi : K,
) -> Iter[K] {
  self.inner.range(lo, hi).iter().map(pair => pair.0)
}

///|
/// Removes all elements from the set in `O(1)` time.
pub fn[K] BTreeSet::clear(self : BTreeSet[K]) -> Unit {
  self.inner = BTreeMap::empty()
}

///|
/// Removes every element for which `pred(key)` returns `true` and appends the
/// removed elements in ascending order into `dst` (combining Rust `extract_if`
/// with Go-style caller-buffer reuse).
#locals(pred)
pub fn[K : Compare] BTreeSet::extract_if(
  self : BTreeSet[K],
  pred : (K) -> Bool raise?,
  dst : Array[K],
) -> Unit raise? {
  let start = dst.length()
  errdefer dst.truncate(start)
  for k in self.iter() {
    if pred(k) {
      dst.push(k)
    }
  }
  for i in start..<dst.length() {
    ignore(self.remove(dst[i]))
  }
}

///|
/// Retains only elements satisfying `pred`.
pub fn[K : Compare] BTreeSet::retain(
  self : BTreeSet[K],
  pred : (K) -> Bool raise?,
) -> Unit raise? {
  self.inner.retain((k, _) => pred(k))
}

///|
/// Returns a new set containing elements from either `self` or `other`.
pub fn[K : Compare] BTreeSet::union(
  self : BTreeSet[K],
  other : BTreeSet[K],
) -> BTreeSet[K] {
  let out : BTreeSet[K] = BTreeSet([])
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
pub fn[K : Compare] BTreeSet::intersection(
  self : BTreeSet[K],
  other : BTreeSet[K],
) -> BTreeSet[K] {
  let (small, large) = if self.length() <= other.length() {
    (self, other)
  } else {
    (other, self)
  }
  let out : BTreeSet[K] = BTreeSet([])
  for k in small.iter() {
    if large.contains(k) {
      ignore(out.insert(k))
    }
  }
  out
}

///|
/// Returns a new set containing elements in `self` not in `other`.
pub fn[K : Compare] BTreeSet::difference(
  self : BTreeSet[K],
  other : BTreeSet[K],
) -> BTreeSet[K] {
  let out : BTreeSet[K] = BTreeSet([])
  for k in self.iter() {
    if !other.contains(k) {
      ignore(out.insert(k))
    }
  }
  out
}

///|
/// Returns `true` if every element of `self` is also in `other`.
pub fn[K : Compare] BTreeSet::is_subset(
  self : BTreeSet[K],
  other : BTreeSet[K],
) -> Bool {
  guard self.length() <= other.length() else { false }
  for k in self.iter() {
    guard other.contains(k) else { return false }
  }
  true
}

///|
/// Returns `true` if `self` and `other` have no elements in common.
pub fn[K : Compare] BTreeSet::is_disjoint(
  self : BTreeSet[K],
  other : BTreeSet[K],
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
/// Visits every element in ascending order without allocating an iterator.
pub fn[K] BTreeSet::each(
  self : BTreeSet[K],
  f : (K) -> Unit raise?,
) -> Unit raise? {
  self.inner.each((k, _) => f(k))
}

///|
/// Iterates over all elements in ascending order.
pub fn[K] BTreeSet::iter(self : BTreeSet[K]) -> Iter[K] {
  self.inner.keys()
}

///|
/// Appends all elements `k` with `lo <= k <= hi` in ascending order into `dst`
/// (Go-style caller-buffer reuse).
pub fn[K : Compare] BTreeSet::range_into(
  self : BTreeSet[K],
  lo : K,
  hi : K,
  dst : Array[K],
) -> Unit {
  for k in self.range(lo, hi) {
    dst.push(k)
  }
}

///|
#inline
fn[K] btree_set_append_to(src : BTreeSet[K], dst : Array[K]) -> Unit {
  guard src.inner.len > 0 else { return }
  dst.reserve_capacity(dst.length() + src.inner.len)
  src.inner.each((k, _) => dst.push(k))
}

///|
/// Appends all elements in ascending order into `dst` (Go-style caller-buffer
/// reuse).
pub fn[K] BTreeSet::append_to(self : BTreeSet[K], dst : Array[K]) -> Unit {
  btree_set_append_to(self, dst)
}

///|
/// Moves all elements in ascending order into `dst` and clears the set.
pub fn[K] BTreeSet::drain_into(self : BTreeSet[K], dst : Array[K]) -> Unit {
  btree_set_append_to(self, dst)
  self.clear()
}

///|
/// Collects all elements in ascending order into an `Array[K]`.
pub fn[K] BTreeSet::to_array(self : BTreeSet[K]) -> Array[K] {
  let out : Array[K] = Array(capacity=self.length())
  self.append_to(out)
  out
}

///|
pub impl[K] Default for BTreeSet[K] with fn default() {
  { inner: BTreeMap::empty(), }
}

///|
pub impl[K : Eq] Eq for BTreeSet[K] with fn equal(self, other) {
  self.inner == other.inner
}

///|
pub impl[K : @debug.Debug] @debug.Debug for BTreeSet[K] with fn to_repr(self) {
  @debug.Repr::opaque_("BTreeSet", Repr(self.to_array()))
}
