// ── Types & Construction ──────────────────────────────────────────────

///|
/// Sorted associative map backed by two parallel contiguous arrays (`keys` and
/// `vals`), inspired by C++23 `std::flat_map` and `boost::container::flat_map`.
///
/// Excels for read-heavy small-to-medium ordered maps where minimal memory
/// footprint, `O(log n)` binary-search lookup, and contiguous cache-line
/// iteration beat pointer-based trees.
///
/// # Example
/// ```mbt check
/// test {
///   let m = @flat_map.SortedFlatMap([(3, "c"), (1, "a"), (2, "b")])
///   debug_inspect(m, content="<SortedFlatMap: { 1: \"a\", 2: \"b\", 3: \"c\" }>")
///   debug_inspect(m.get(2), content="Some(\"b\")")
/// }
/// ```
pub struct SortedFlatMap[K, V] {
  priv keys_arr : Array[K]
  priv vals_arr : Array[V]
}

///|
fn[K, V] SortedFlatMap::empty(capacity~ : Int32 = 0) -> SortedFlatMap[K, V] {
  let cap = if capacity < 0 { 0 } else { capacity }
  SortedFlatMap::{
    keys_arr: Array(capacity=cap),
    vals_arr: Array(capacity=cap),
  }
}

///|
/// Builds a `SortedFlatMap` from `entries`, optionally pre-allocating space for
/// at least `capacity` entries. Duplicate keys keep the last value in input order.
#alias(from_array)
pub fn[K : Compare, V] SortedFlatMap::SortedFlatMap(
  entries : ArrayView[(K, V)],
  capacity~ : Int32 = 0,
) -> SortedFlatMap[K, V] {
  let target = if entries.length() > capacity {
    entries.length()
  } else {
    capacity
  }
  let map : SortedFlatMap[K, V] = SortedFlatMap::empty(capacity=target)
  for pair in entries {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

///|
/// Builds a `SortedFlatMap` in `O(n)` time from `entries` whose keys are
/// already in non-decreasing order; falls back to sorted inserts if any pair is
/// out of order. Duplicate keys keep the last value.
pub fn[K : Compare, V] SortedFlatMap::from_sorted_array(
  entries : ArrayView[(K, V)],
) -> SortedFlatMap[K, V] {
  let map : SortedFlatMap[K, V] = SortedFlatMap::empty(
    capacity=entries.length(),
  )
  for pair in entries {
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
/// Creates a `SortedFlatMap` by collecting `(key, value)` pairs from `iter`.
pub fn[K : Compare, V] SortedFlatMap::from_iter(
  iter : Iter[(K, V)],
) -> SortedFlatMap[K, V] {
  let map : SortedFlatMap[K, V] = SortedFlatMap::empty()
  for pair in iter {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

// ── Inspection & Binary Search ────────────────────────────────────────

///|
/// Returns the number of entries in this map in `O(1)` time.
pub fn[K, V] SortedFlatMap::length(self : SortedFlatMap[K, V]) -> Int32 {
  self.keys_arr.length()
}

///|
/// Returns `true` if the map is empty.
pub fn[K, V] SortedFlatMap::is_empty(self : SortedFlatMap[K, V]) -> Bool {
  self.keys_arr.is_empty()
}

///|
/// Returns the first index `i` such that `keys[i] >= key` in `O(log n)` time,
/// or `length` if all keys are strictly less than `key`.
pub fn[K : Compare, V] SortedFlatMap::lower_bound(
  self : SortedFlatMap[K, V],
  key : K,
) -> Int32 {
  for lo = 0, hi = self.keys_arr.length(); lo < hi; {
    let mid = lo + ((hi - lo) >> 1)
    if self.keys_arr[mid].compare(key) < 0 {
      continue mid + 1, hi
    } else {
      continue lo, mid
    }
  } nobreak {
    lo
  }
}

///|
/// Returns the first index `i` such that `keys[i] > key` in `O(log n)` time,
/// or `length` if no key is strictly greater than `key`.
pub fn[K : Compare, V] SortedFlatMap::upper_bound(
  self : SortedFlatMap[K, V],
  key : K,
) -> Int32 {
  for lo = 0, hi = self.keys_arr.length(); lo < hi; {
    let mid = lo + ((hi - lo) >> 1)
    if self.keys_arr[mid].compare(key) <= 0 {
      continue mid + 1, hi
    } else {
      continue lo, mid
    }
  } nobreak {
    lo
  }
}

// ── Lookup & Mutation ─────────────────────────────────────────────────

///|
/// Returns `true` if `key` is present (`O(log n)`).
pub fn[K : Compare, V] SortedFlatMap::contains(
  self : SortedFlatMap[K, V],
  key : K,
) -> Bool {
  let idx = self.lower_bound(key)
  idx < self.keys_arr.length() && self.keys_arr[idx].compare(key) == 0
}

///|
/// Returns the value associated with `key` in `O(log n)` time, or `None` if
/// absent.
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
/// Inserts or updates `(key, value)` in sorted order (`O(log n)` lookup, `O(n)`
/// shift on new key), returning the previous value if `key` already existed.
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
/// Returns the existing value for `key`, or computes and inserts `init()` if
/// absent using a single binary search.
pub fn[K : Compare, V] SortedFlatMap::get_or_init(
  self : SortedFlatMap[K, V],
  key : K,
  init : () -> V raise?,
) -> V raise? {
  let idx = self.lower_bound(key)
  if idx < self.keys_arr.length() && self.keys_arr[idx].compare(key) == 0 {
    self.vals_arr[idx]
  } else {
    let val = init()
    self.keys_arr.insert(idx, key)
    self.vals_arr.insert(idx, val)
    val
  }
}

///|
/// Atomically inspects, inserts, updates, or removes `key` using a single
/// binary search (inspired by OCaml Jane Street `Core` `Map.change`).
pub fn[K : Compare, V] SortedFlatMap::change(
  self : SortedFlatMap[K, V],
  key : K,
  f : (V?) -> V? raise?,
) -> Unit raise? {
  let idx = self.lower_bound(key)
  if idx < self.keys_arr.length() && self.keys_arr[idx].compare(key) == 0 {
    match f(Some(self.vals_arr[idx])) {
      Some(val) => self.vals_arr[idx] = val
      None => {
        ignore(self.keys_arr.remove(idx))
        ignore(self.vals_arr.remove(idx))
      }
    }
  } else if f(None) is Some(val) {
    self.keys_arr.insert(idx, key)
    self.vals_arr.insert(idx, val)
  }
}

///|
/// Inserts or updates `key` using a single binary search (inspired by OCaml
/// Jane Street `Core` `Map.update`).
pub fn[K : Compare, V] SortedFlatMap::update(
  self : SortedFlatMap[K, V],
  key : K,
  f : (V?) -> V raise?,
) -> Unit raise? {
  self.change(key, prev => Some(f(prev)))
}

///|
/// Removes `key` (`O(n)` shift) and returns its value, or `None` if absent.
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
/// Returns the minimum `(key, value)` pair in `O(1)` time, or `None` if empty.
pub fn[K, V] SortedFlatMap::min(self : SortedFlatMap[K, V]) -> (K, V)? {
  guard !self.keys_arr.is_empty() else { None }
  Some((self.keys_arr[0], self.vals_arr[0]))
}

///|
/// Returns the maximum `(key, value)` pair in `O(1)` time, or `None` if empty.
pub fn[K, V] SortedFlatMap::max(self : SortedFlatMap[K, V]) -> (K, V)? {
  let n = self.keys_arr.length()
  guard n > 0 else { None }
  Some((self.keys_arr[n - 1], self.vals_arr[n - 1]))
}

///|
/// Removes all entries while retaining backing array capacity.
pub fn[K, V] SortedFlatMap::clear(self : SortedFlatMap[K, V]) -> Unit {
  self.keys_arr.clear()
  self.vals_arr.clear()
}

///|
/// Retains only entries for which `pred(key, value)` returns `true` in `O(n)`
/// time via single-pass in-place compaction.
pub fn[K, V] SortedFlatMap::retain(
  self : SortedFlatMap[K, V],
  pred : (K, V) -> Bool raise?,
) -> Unit raise? {
  let mut write = 0
  for read in 0..<self.keys_arr.length() {
    let k = self.keys_arr[read]
    let v = self.vals_arr[read]
    if pred(k, v) {
      if write != read {
        self.keys_arr[write] = k
        self.vals_arr[write] = v
      }
      write += 1
    }
  }
  self.keys_arr.truncate(write)
  self.vals_arr.truncate(write)
}

///|
/// Removes every entry for which `pred(key, value)` returns `true` in `O(n)`
/// time and appends removed `(key, value)` pairs in ascending order into `dst`.
pub fn[K, V] SortedFlatMap::extract_if(
  self : SortedFlatMap[K, V],
  pred : (K, V) -> Bool raise?,
  dst : Array[(K, V)],
) -> Unit raise? {
  let mut write = 0
  for read in 0..<self.keys_arr.length() {
    let k = self.keys_arr[read]
    let v = self.vals_arr[read]
    if pred(k, v) {
      dst.push((k, v))
    } else {
      if write != read {
        self.keys_arr[write] = k
        self.vals_arr[write] = v
      }
      write += 1
    }
  }
  self.keys_arr.truncate(write)
  self.vals_arr.truncate(write)
}

// ── Iteration & Conversion ────────────────────────────────────────────

///|
/// Iterates over all `(key, value)` pairs with `lo <= key <= hi` in ascending
/// order.
pub fn[K : Compare, V] SortedFlatMap::range(
  self : SortedFlatMap[K, V],
  lo : K,
  hi : K,
) -> Iter2[K, V] {
  let start = self.lower_bound(lo)
  let end = self.upper_bound(hi)
  let hint = if end > start { end - start } else { 0 }
  let mut idx = start
  Iter2(
    Iter(
      fn() {
        guard idx < end else { None }
        let cur = idx
        idx += 1
        Some((self.keys_arr[cur], self.vals_arr[cur]))
      },
      size_hint=hint,
    ),
  )
}

///|
/// Iterates over all `(key, value)` pairs in ascending key order.
pub fn[K, V] SortedFlatMap::iter(self : SortedFlatMap[K, V]) -> Iter[(K, V)] {
  let mut i = 0
  Iter(
    fn() {
      guard i < self.keys_arr.length() else { None }
      let cur = i
      i += 1
      Some((self.keys_arr[cur], self.vals_arr[cur]))
    },
    size_hint=self.keys_arr.length(),
  )
}

///|
/// Iterates over all `(key, value)` pairs as a two-element iterator in ascending
/// key order.
pub fn[K, V] SortedFlatMap::iter2(self : SortedFlatMap[K, V]) -> Iter2[K, V] {
  Iter2(self.iter())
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
/// Appends all `(key, value)` pairs with `lo <= key <= hi` in ascending order
/// directly into `dst` without iterator or intermediate array allocation
/// (Go-style caller-buffer reuse).
pub fn[K : Compare, V] SortedFlatMap::range_into(
  self : SortedFlatMap[K, V],
  lo : K,
  hi : K,
  dst : Array[(K, V)],
) -> Unit {
  let start = self.lower_bound(lo)
  let end = self.upper_bound(hi)
  for i in start..<end {
    dst.push((self.keys_arr[i], self.vals_arr[i]))
  }
}

///|
/// Appends all `(key, value)` pairs in ascending key order into `dst`
/// (Go-style caller-buffer reuse).
pub fn[K, V] SortedFlatMap::append_to(
  self : SortedFlatMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  for i in 0..<self.keys_arr.length() {
    dst.push((self.keys_arr[i], self.vals_arr[i]))
  }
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

// ── Trait Implementations ─────────────────────────────────────────────

///|
pub impl[K, V] Default for SortedFlatMap[K, V] with fn default() {
  SortedFlatMap::empty()
}

///|
pub impl[K : Eq, V : Eq] Eq for SortedFlatMap[K, V] with fn equal(self, other) {
  self.keys_arr == other.keys_arr && self.vals_arr == other.vals_arr
}

///|
pub impl[K : @debug.Debug, V : @debug.Debug] @debug.Debug for SortedFlatMap[
  K,
  V,
] with fn to_repr(self) {
  @debug.Repr::opaque_(
    "SortedFlatMap",
    @debug.Repr::map([ for k, v in self.iter2() => (Repr(k), Repr(v)) ]),
  )
}
