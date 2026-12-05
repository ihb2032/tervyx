///|
/// Cache-friendly ordered set backed by `BTreeMap[K, Unit]`.
pub struct BTreeSet[K] {
  priv inner : BTreeMap[K, Unit]
}

///|
/// Creates an empty `BTreeSet`.
pub fn[K] BTreeSet::new() -> BTreeSet[K] {
  BTreeSet::{ inner: BTreeMap::new(), }
}

///|
/// Creates a `BTreeSet` from an array of keys (never retains caller array).
pub fn[K : Compare] BTreeSet::from_array(values : Array[K]) -> BTreeSet[K] {
  let copied = values.copy()
  let set = BTreeSet::new()
  for x in copied {
    ignore(set.insert(x))
  }
  set
}

///|
/// Creates a `BTreeSet` by collecting elements from `iter`.
pub fn[K : Compare] BTreeSet::from_iter(iter : Iter[K]) -> BTreeSet[K] {
  let set = BTreeSet::new()
  for x in iter {
    ignore(set.insert(x))
  }
  set
}

///|
/// Returns the number of elements in the set.
pub fn[K] BTreeSet::length(self : BTreeSet[K]) -> Int32 {
  self.inner.length()
}

///|
/// Returns `true` if the set is empty.
pub fn[K] BTreeSet::is_empty(self : BTreeSet[K]) -> Bool {
  self.inner.is_empty()
}

///|
/// Returns `true` if `key` is present.
pub fn[K : Compare] BTreeSet::contains(self : BTreeSet[K], key : K) -> Bool {
  self.inner.contains(key)
}

///|
/// Inserts `key` into the set. Returns `true` if `key` was newly inserted.
pub fn[K : Compare] BTreeSet::insert(self : BTreeSet[K], key : K) -> Bool {
  self.inner.set(key, ()) is None
}

///|
/// Removes `key` from the set. Returns `true` if `key` was present.
pub fn[K : Compare] BTreeSet::remove(self : BTreeSet[K], key : K) -> Bool {
  self.inner.remove(key) is Some(_)
}

///|
/// Returns the smallest element, or `None` if empty.
pub fn[K] BTreeSet::min(self : BTreeSet[K]) -> K? {
  match self.inner.min() {
    Some((k, _)) => Some(k)
    None => None
  }
}

///|
/// Returns the largest element, or `None` if empty.
pub fn[K] BTreeSet::max(self : BTreeSet[K]) -> K? {
  match self.inner.max() {
    Some((k, _)) => Some(k)
    None => None
  }
}

///|
/// Removes and returns the smallest element, or `None` if empty.
pub fn[K] BTreeSet::pop_min(self : BTreeSet[K]) -> K? {
  match self.inner.pop_min() {
    Some((k, _)) => Some(k)
    None => None
  }
}

///|
/// Removes and returns the largest element, or `None` if empty.
pub fn[K] BTreeSet::pop_max(self : BTreeSet[K]) -> K? {
  match self.inner.pop_max() {
    Some((k, _)) => Some(k)
    None => None
  }
}

///|
/// Lazily iterates over all elements `k` with `lo <= k <= hi` in ascending order.
pub fn[K : Compare] BTreeSet::range(
  self : BTreeSet[K],
  lo : K,
  hi : K,
) -> Iter[K] {
  self.inner.range(lo, hi).iter().map(pair => pair.0)
}

///|
/// Removes all elements from the set.
pub fn[K] BTreeSet::clear(self : BTreeSet[K]) -> Unit {
  self.inner.clear()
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
  let out = BTreeSet::new()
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
  let out = BTreeSet::new()
  for k in self.iter() {
    if other.contains(k) {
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
  let out = BTreeSet::new()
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
  if self.length() > other.length() {
    return false
  }
  for k in self.iter() {
    if !other.contains(k) {
      return false
    }
  }
  true
}

///|
/// Returns `true` if `self` and `other` have no elements in common.
pub fn[K : Compare] BTreeSet::is_disjoint(
  self : BTreeSet[K],
  other : BTreeSet[K],
) -> Bool {
  for k in self.iter() {
    if other.contains(k) {
      return false
    }
  }
  true
}

///|
/// Iterates over all elements in ascending order.
pub fn[K] BTreeSet::iter(self : BTreeSet[K]) -> Iter[K] {
  self.inner.keys()
}

///|
/// Collects all elements in ascending order into an `Array[K]`.
pub fn[K] BTreeSet::to_array(self : BTreeSet[K]) -> Array[K] {
  self.iter().collect()
}

///|
pub impl[K : Eq] Eq for BTreeSet[K] with fn equal(self, other) {
  self.inner == other.inner
}
