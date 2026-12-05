///|
/// High-performance open-addressed SwissTable hash set backed by `FlatHashMap`.
pub struct FlatHashSet[K] {
  priv inner : FlatHashMap[K, Unit]
}

///|
/// Creates an empty `FlatHashSet` with optional initial `capacity`.
pub fn[K] FlatHashSet::new(capacity~ : Int32 = 0) -> FlatHashSet[K] {
  FlatHashSet::{ inner: FlatHashMap::new(capacity~), }
}

///|
/// Creates a `FlatHashSet` from an array of keys (never retains the caller's array).
pub fn[K : Hash + Eq] FlatHashSet::from_array(
  values : Array[K],
) -> FlatHashSet[K] {
  let copied = values.copy()
  let set = FlatHashSet::new(capacity=copied.length())
  for x in copied {
    ignore(set.insert(x))
  }
  set
}

///|
/// Creates a `FlatHashSet` by collecting elements from `iter`.
pub fn[K : Hash + Eq] FlatHashSet::from_iter(iter : Iter[K]) -> FlatHashSet[K] {
  let set = FlatHashSet::new()
  for x in iter {
    ignore(set.insert(x))
  }
  set
}

///|
/// Returns the number of elements in the set.
pub fn[K] FlatHashSet::length(self : FlatHashSet[K]) -> Int32 {
  self.inner.length()
}

///|
/// Returns `true` if the set contains no elements.
pub fn[K] FlatHashSet::is_empty(self : FlatHashSet[K]) -> Bool {
  self.inner.is_empty()
}

///|
/// Returns the allocated bucket capacity.
pub fn[K] FlatHashSet::capacity(self : FlatHashSet[K]) -> Int32 {
  self.inner.capacity()
}

///|
/// Returns `true` if `key` is present in the set.
pub fn[K : Hash + Eq] FlatHashSet::contains(
  self : FlatHashSet[K],
  key : K,
) -> Bool {
  self.inner.contains(key)
}

///|
/// Inserts `key` into the set. Returns `true` if `key` was newly added.
pub fn[K : Hash + Eq] FlatHashSet::insert(
  self : FlatHashSet[K],
  key : K,
) -> Bool {
  self.inner.insert_if_absent(key, ())
}

///|
/// Removes `key` from the set. Returns `true` if `key` was present.
pub fn[K : Hash + Eq] FlatHashSet::remove(
  self : FlatHashSet[K],
  key : K,
) -> Bool {
  self.inner.remove(key) is Some(_)
}

///|
/// Removes all elements while keeping allocated capacity.
pub fn[K] FlatHashSet::clear(self : FlatHashSet[K]) -> Unit {
  self.inner.clear()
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
/// Retains only elements satisfying `pred`.
pub fn[K] FlatHashSet::retain(
  self : FlatHashSet[K],
  pred : (K) -> Bool raise?,
) -> Unit raise? {
  self.inner.retain((k, _) => pred(k))
}

///|
/// Returns a new set containing all elements present in either `self` or `other`.
pub fn[K : Hash + Eq] FlatHashSet::union(
  self : FlatHashSet[K],
  other : FlatHashSet[K],
) -> FlatHashSet[K] {
  let out = FlatHashSet::new(capacity=self.length() + other.length())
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
  let out = FlatHashSet::new()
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
  let out = FlatHashSet::new()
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
    if large.contains(k) {
      return false
    }
  }
  true
}

///|
/// Iterates over all elements in bucket order.
pub fn[K] FlatHashSet::iter(self : FlatHashSet[K]) -> Iter[K] {
  self.inner.keys()
}

///|
/// Collects all elements into a fresh `Array[K]`.
pub fn[K] FlatHashSet::to_array(self : FlatHashSet[K]) -> Array[K] {
  self.iter().collect()
}

///|
pub impl[K : Hash + Eq] Eq for FlatHashSet[K] with fn equal(self, other) {
  self.inner == other.inner
}
