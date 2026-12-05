///|
/// Sorted associative map backed by two parallel contiguous arrays (`keys` and
/// `vals`), inspired by C++23 `std::flat_map` and `boost::container::flat_map`.
///
/// Excels for read-heavy small-to-medium ordered maps where minimal memory
/// footprint, binary-search lookup, and contiguous cache-line iteration beat
/// pointer-based trees.
pub struct SortedFlatMap[K, V] {
  priv keys_arr : Array[K]
  priv vals_arr : Array[V]
}

///|
/// Creates an empty `SortedFlatMap` with optional initial `capacity`.
pub fn[K, V] SortedFlatMap::new(capacity~ : Int32 = 0) -> SortedFlatMap[K, V] {
  let cap = if capacity < 0 { 0 } else { capacity }
  SortedFlatMap::{
    keys_arr: Array(capacity=cap),
    vals_arr: Array(capacity=cap),
  }
}

///|
/// Builds a `SortedFlatMap` from an unsorted array of `(key, value)` pairs.
/// Duplicate keys keep the last value in input order. Never retains caller array.
pub fn[K : Compare, V] SortedFlatMap::from_array(
  entries : Array[(K, V)],
) -> SortedFlatMap[K, V] {
  let copied = entries.copy()
  let map = SortedFlatMap::new(capacity=copied.length())
  for pair in copied {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

///|
/// Builds a `SortedFlatMap` in O(N) from an array whose keys are already in
/// non-decreasing order; falls back to sorting inserts if any pair is out of order.
/// Duplicate keys keep the last value. Never retains caller array.
pub fn[K : Compare, V] SortedFlatMap::from_sorted_array(
  entries : Array[(K, V)],
) -> SortedFlatMap[K, V] {
  let copied = entries.copy()
  let n = copied.length()
  let map = SortedFlatMap::new(capacity=n)
  for pair in copied {
    let (k, v) = pair
    let len = map.keys_arr.length()
    if len == 0 {
      map.keys_arr.push(k)
      map.vals_arr.push(v)
    } else {
      let cmp = map.keys_arr[len - 1].compare(k)
      if cmp < 0 {
        map.keys_arr.push(k)
        map.vals_arr.push(v)
      } else if cmp == 0 {
        map.vals_arr[len - 1] = v
      } else {
        ignore(map.set(k, v))
      }
    }
  }
  map
}

///|
/// Returns the number of entries in this map.
pub fn[K, V] SortedFlatMap::length(self : SortedFlatMap[K, V]) -> Int32 {
  self.keys_arr.length()
}

///|
/// Returns `true` if the map is empty.
pub fn[K, V] SortedFlatMap::is_empty(self : SortedFlatMap[K, V]) -> Bool {
  self.keys_arr.is_empty()
}

///|
/// Returns the first index `i` such that `keys[i] >= key`, or `length` if all
/// keys are strictly less than `key`.
pub fn[K : Compare, V] SortedFlatMap::lower_bound(
  self : SortedFlatMap[K, V],
  key : K,
) -> Int32 {
  let mut lo = 0
  let mut hi = self.keys_arr.length()
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    if self.keys_arr[mid].compare(key) < 0 {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// Returns the first index `i` such that `keys[i] > key`, or `length` if no
/// key is strictly greater than `key`.
pub fn[K : Compare, V] SortedFlatMap::upper_bound(
  self : SortedFlatMap[K, V],
  key : K,
) -> Int32 {
  let mut lo = 0
  let mut hi = self.keys_arr.length()
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    if self.keys_arr[mid].compare(key) <= 0 {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// Returns `true` if `key` is present.
pub fn[K : Compare, V] SortedFlatMap::contains(
  self : SortedFlatMap[K, V],
  key : K,
) -> Bool {
  let idx = self.lower_bound(key)
  idx < self.keys_arr.length() && self.keys_arr[idx].compare(key) == 0
}

///|
/// Returns the value associated with `key`, or `None` if absent.
pub fn[K : Compare, V] SortedFlatMap::get(
  self : SortedFlatMap[K, V],
  key : K,
) -> V? {
  let idx = self.lower_bound(key)
  if idx < self.keys_arr.length() && self.keys_arr[idx].compare(key) == 0 {
    Some(self.vals_arr[idx])
  } else {
    None
  }
}

///|
/// Inserts or updates `(key, value)` in sorted order, returning the previous
/// value if `key` already existed.
pub fn[K : Compare, V] SortedFlatMap::set(
  self : SortedFlatMap[K, V],
  key : K,
  value : V,
) -> V? {
  let idx = self.lower_bound(key)
  if idx < self.keys_arr.length() && self.keys_arr[idx].compare(key) == 0 {
    let prev = self.vals_arr[idx]
    self.vals_arr[idx] = value
    Some(prev)
  } else {
    self.keys_arr.insert(idx, key)
    self.vals_arr.insert(idx, value)
    None
  }
}

///|
/// Removes `key` and returns its value, or `None` if absent.
pub fn[K : Compare, V] SortedFlatMap::remove(
  self : SortedFlatMap[K, V],
  key : K,
) -> V? {
  let idx = self.lower_bound(key)
  if idx < self.keys_arr.length() && self.keys_arr[idx].compare(key) == 0 {
    ignore(self.keys_arr.remove(idx))
    Some(self.vals_arr.remove(idx))
  } else {
    None
  }
}

///|
/// Returns the minimum `(key, value)` pair, or `None` if empty.
pub fn[K, V] SortedFlatMap::min(self : SortedFlatMap[K, V]) -> (K, V)? {
  if self.keys_arr.is_empty() {
    None
  } else {
    Some((self.keys_arr[0], self.vals_arr[0]))
  }
}

///|
/// Returns the maximum `(key, value)` pair, or `None` if empty.
pub fn[K, V] SortedFlatMap::max(self : SortedFlatMap[K, V]) -> (K, V)? {
  let n = self.keys_arr.length()
  if n == 0 {
    None
  } else {
    Some((self.keys_arr[n - 1], self.vals_arr[n - 1]))
  }
}

///|
/// Iterates over all `(key, value)` pairs with `lo <= key <= hi` in ascending order.
pub fn[K : Compare, V] SortedFlatMap::range(
  self : SortedFlatMap[K, V],
  lo : K,
  hi : K,
) -> Iter2[K, V] {
  let start = self.lower_bound(lo)
  let end = self.upper_bound(hi)
  let mut idx = start
  Iter2(
    Iter(fn() {
      if idx < end {
        let cur = idx
        idx += 1
        Some((self.keys_arr[cur], self.vals_arr[cur]))
      } else {
        None
      }
    }),
  )
}

///|
/// Removes all entries while retaining backing array capacity.
pub fn[K, V] SortedFlatMap::clear(self : SortedFlatMap[K, V]) -> Unit {
  self.keys_arr.clear()
  self.vals_arr.clear()
}

///|
/// Iterates over all `(key, value)` pairs in ascending key order.
pub fn[K, V] SortedFlatMap::iter2(self : SortedFlatMap[K, V]) -> Iter2[K, V] {
  let mut i = 0
  Iter2(
    Iter(fn() {
      if i < self.keys_arr.length() {
        let cur = i
        i += 1
        Some((self.keys_arr[cur], self.vals_arr[cur]))
      } else {
        None
      }
    }),
  )
}

///|
/// Iterates over all keys in ascending order.
pub fn[K, V] SortedFlatMap::keys(self : SortedFlatMap[K, V]) -> Iter[K] {
  self.keys_arr.iter()
}

///|
/// Iterates over all values in ascending key order.
pub fn[K, V] SortedFlatMap::values(self : SortedFlatMap[K, V]) -> Iter[V] {
  self.vals_arr.iter()
}

///|
/// Collects all `(key, value)` pairs in ascending key order into a fresh `Array`.
pub fn[K, V] SortedFlatMap::to_array(
  self : SortedFlatMap[K, V],
) -> Array[(K, V)] {
  let out : Array[(K, V)] = Array(capacity=self.keys_arr.length())
  for i in 0..<self.keys_arr.length() {
    out.push((self.keys_arr[i], self.vals_arr[i]))
  }
  out
}

///|
pub impl[K : Eq, V : Eq] Eq for SortedFlatMap[K, V] with fn equal(self, other) {
  self.keys_arr == other.keys_arr && self.vals_arr == other.vals_arr
}
