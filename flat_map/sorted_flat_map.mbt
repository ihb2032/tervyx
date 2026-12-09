// SAFETY NOTE
// `keys_arr` and `vals_arr` always have equal length `cap >= len >= 0`, with
// `keys_arr[0..<len]` strictly sorted in ascending `Compare` order. Every
// `unsafe_get` / `unsafe_set` operates within `0..<len` (or `0..<=len` after
// `ensure_cap` guarantees `len < cap`).

///|
/// Sorted associative map backed by two parallel contiguous `FixedArray`
/// buffers (`keys_arr` and `vals_arr`), inspired by C++23 `std::flat_map` and
/// `boost::container::flat_map`.
///
/// Excels for read-heavy small-to-medium ordered maps where minimal memory
/// footprint, formally verified `O(log n)` binary-search lookup, and contiguous
/// cache-line iteration beat pointer-based trees.
///
/// Note: Keys must define a consistent total order under `Compare`.
/// Floating-point `NaN` values violate total ordering and should not be used
/// as keys.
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
  priv mut keys_arr : FixedArray[K]
  priv mut vals_arr : FixedArray[V]
  priv mut len : Int32
  priv mut init_cap : Int32
  priv mut ver : Int32
}

///|
const SORTED_MAX_CAP : Int32 = 1073741824

///|
/// Overflow-safe growth capacity for `SortedFlatMap`.
fn sorted_grow_cap(
  cur_cap : Int32,
) -> Int32 where {
  proof_require: 1 <= cur_cap && cur_cap < 1073741824,
  proof_ensure: res => sorted_grow_cap_ok(cur_cap, res),
} {
  if cur_cap >= 536870912 {
    SORTED_MAX_CAP
  } else {
    cur_cap * 2
  }
}

///|
#inline
fn[K, V] SortedFlatMap::empty(capacity~ : Int32 = 0) -> SortedFlatMap[K, V] {
  { keys_arr: [], vals_arr: [], len: 0, init_cap: capacity, ver: 0, }
}

///|
/// Builds a `SortedFlatMap` from `entries`, optionally pre-allocating space for
/// at least `capacity` entries. Duplicate keys keep the last value in input order.
#alias(from_array)
pub fn[K : Compare, V] SortedFlatMap::SortedFlatMap(
  entries : ArrayView[(K, V)],
  capacity~ : Int32 = 0,
) -> SortedFlatMap[K, V] {
  let map : SortedFlatMap[K, V] = SortedFlatMap::empty(
    capacity=max_cap(entries.length(), capacity),
  )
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
    let n = map.len
    if n == 0 {
      map.insert_at(0, k, v)
    } else {
      let cmp = map.keys_arr.unsafe_get(n - 1).compare(k)
      if cmp < 0 {
        map.insert_at(n, k, v)
      } else if cmp == 0 {
        map.vals_arr.unsafe_set(n - 1, v)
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

///|
#inline(never)
fn[K, V] SortedFlatMap::ensure_cap(
  self : SortedFlatMap[K, V],
  k : K,
  v : V,
) -> Unit {
  let cur_cap = self.keys_arr.length()
  if cur_cap == 0 {
    let cap = if self.init_cap > 0 { self.init_cap } else { 8 }
    self.keys_arr = FixedArray::make(cap, k)
    self.vals_arr = FixedArray::make(cap, v)
  } else if self.len == cur_cap {
    let new_cap = sorted_grow_cap(cur_cap)
    let nk = FixedArray::make(new_cap, k)
    let nv = FixedArray::make(new_cap, v)
    self.keys_arr.blit_to(nk, len=self.len)
    self.vals_arr.blit_to(nv, len=self.len)
    self.keys_arr = nk
    self.vals_arr = nv
  }
}

///|
fn[K, V] SortedFlatMap::insert_at(
  self : SortedFlatMap[K, V],
  idx : Int32,
  k : K,
  v : V,
) -> Unit {
  self.ensure_cap(k, v)
  let n = self.len
  for i = n; i > idx; i = i - 1 {
    self.keys_arr.unsafe_set(i, self.keys_arr.unsafe_get(i - 1))
    self.vals_arr.unsafe_set(i, self.vals_arr.unsafe_get(i - 1))
  }
  self.keys_arr.unsafe_set(idx, k)
  self.vals_arr.unsafe_set(idx, v)
  self.len = n + 1
  self.ver += 1
}

///|
fn[K, V] SortedFlatMap::remove_at(self : SortedFlatMap[K, V], idx : Int32) -> V {
  let removed = self.vals_arr.unsafe_get(idx)
  let new_len = self.len - 1
  for i in idx..<new_len {
    self.keys_arr.unsafe_set(i, self.keys_arr.unsafe_get(i + 1))
    self.vals_arr.unsafe_set(i, self.vals_arr.unsafe_get(i + 1))
  }
  self.len = new_len
  self.ver += 1
  if new_len > 0 {
    self.keys_arr.unsafe_set(new_len, self.keys_arr.unsafe_get(0))
    self.vals_arr.unsafe_set(new_len, self.vals_arr.unsafe_get(0))
  } else {
    self.init_cap = self.keys_arr.length()
    self.keys_arr = []
    self.vals_arr = []
  }
  removed
}

///|
fn[K, V] SortedFlatMap::truncate_to(
  self : SortedFlatMap[K, V],
  new_len : Int32,
) -> Unit {
  if new_len == 0 {
    if self.keys_arr.length() > 0 {
      self.init_cap = self.keys_arr.length()
      self.keys_arr = []
      self.vals_arr = []
    }
    self.len = 0
  } else {
    let live_k = self.keys_arr.unsafe_get(0)
    let live_v = self.vals_arr.unsafe_get(0)
    for i in new_len..<self.len {
      self.keys_arr.unsafe_set(i, live_k)
      self.vals_arr.unsafe_set(i, live_v)
    }
    self.len = new_len
  }
  self.ver += 1
}

///|
/// Returns the number of entries in this map in `O(1)` time.
#inline
pub fn[K, V] SortedFlatMap::length(self : SortedFlatMap[K, V]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the map is empty.
#inline
pub fn[K, V] SortedFlatMap::is_empty(self : SortedFlatMap[K, V]) -> Bool {
  self.len == 0
}

///|
fn[K : Compare] sorted_lower_bound(
  keys : FixedArray[K],
  len : Int32,
  key : K,
) -> Int32 where {
  proof_require: sorted_keys_ok(keys, len),
  proof_ensure: res => lower_bound_post(keys, len, key, res),
} {
  for lo = 0, hi = len; lo < hi; {
    let mid = lo + (hi - lo) / 2
    if keys.unsafe_get(mid) < key {
      continue mid + 1, hi
    } else {
      continue lo, mid
    }
  } nobreak {
    lo
  } where {
    proof_invariant: 0 <= lo && lo <= hi && hi <= len,
    proof_invariant: ∀ i : Int32,
      0 <= i && i < lo → keys[i].compare(key) < 0,
    proof_invariant: ∀ i : Int32,
      hi <= i && i < len → keys[i].compare(key) >= 0,
    proof_yield: res => lower_bound_post(keys, len, key, res),
  }
}

///|
fn[K : Compare] sorted_upper_bound(
  keys : FixedArray[K],
  len : Int32,
  key : K,
) -> Int32 where {
  proof_require: sorted_keys_ok(keys, len),
  proof_ensure: res => upper_bound_post(keys, len, key, res),
} {
  for lo = 0, hi = len; lo < hi; {
    let mid = lo + (hi - lo) / 2
    if keys.unsafe_get(mid) <= key {
      continue mid + 1, hi
    } else {
      continue lo, mid
    }
  } nobreak {
    lo
  } where {
    proof_invariant: 0 <= lo && lo <= hi && hi <= len,
    proof_invariant: ∀ i : Int32,
      0 <= i && i < lo → keys[i].compare(key) <= 0,
    proof_invariant: ∀ i : Int32,
      hi <= i && i < len → keys[i].compare(key) > 0,
    proof_yield: res => upper_bound_post(keys, len, key, res),
  }
}

///|
fn[K : Compare] sorted_search(
  keys : FixedArray[K],
  len : Int32,
  key : K,
) -> Int32 where {
  proof_require: sorted_keys_ok(keys, len),
  proof_ensure: res => sorted_search_post(keys, len, key, res),
} {
  for lo = 0, hi = len; lo < hi; {
    let mid = lo + (hi - lo) / 2
    let k = keys.unsafe_get(mid)
    if k < key {
      continue mid + 1, hi
    } else if key < k {
      continue lo, mid
    } else {
      break mid
    }
  } nobreak {
    -(lo + 1)
  } where {
    proof_invariant: 0 <= lo && lo <= hi && hi <= len,
    proof_invariant: ∀ i : Int32,
      0 <= i && i < lo → keys[i].compare(key) < 0,
    proof_invariant: ∀ i : Int32,
      hi <= i && i < len → keys[i].compare(key) > 0,
    proof_yield: res => sorted_search_post(keys, len, key, res),
  }
}

///|
/// Returns the first index `i` such that `keys[i] >= key` in `O(log n)` time,
/// or `length` if all keys are strictly less than `key`.
pub fn[K : Compare, V] SortedFlatMap::lower_bound(
  self : SortedFlatMap[K, V],
  key : K,
) -> Int32 {
  sorted_lower_bound(self.keys_arr, self.len, key)
}

///|
/// Returns the first index `i` such that `keys[i] > key` in `O(log n)` time,
/// or `length` if no key is strictly greater than `key`.
pub fn[K : Compare, V] SortedFlatMap::upper_bound(
  self : SortedFlatMap[K, V],
  key : K,
) -> Int32 {
  sorted_upper_bound(self.keys_arr, self.len, key)
}

///|
/// Returns `true` if `key` is present (`O(log n)`).
pub fn[K : Compare, V] SortedFlatMap::contains(
  self : SortedFlatMap[K, V],
  key : K,
) -> Bool {
  sorted_search(self.keys_arr, self.len, key) >= 0
}

///|
/// Returns the value associated with `key` in `O(log n)` time, or `None` if
/// absent.
pub fn[K : Compare, V] SortedFlatMap::get(
  self : SortedFlatMap[K, V],
  key : K,
) -> V? {
  let pos = sorted_search(self.keys_arr, self.len, key)
  if pos >= 0 {
    Some(self.vals_arr.unsafe_get(pos))
  } else {
    None
  }
}

///|
/// Inserts or updates `(key, value)` in sorted order (`O(log n)` lookup, `O(n)`
/// shift on new key), returning the previous value if `key` already existed.
#owned(key, value)
pub fn[K : Compare, V] SortedFlatMap::set(
  self : SortedFlatMap[K, V],
  key : K,
  value : V,
) -> V? {
  let pos = sorted_search(self.keys_arr, self.len, key)
  if pos >= 0 {
    let prev = self.vals_arr.unsafe_get(pos)
    self.vals_arr.unsafe_set(pos, value)
    Some(prev)
  } else {
    self.insert_at(-(pos + 1), key, value)
    None
  }
}

///|
/// Returns the existing value for `key`, or computes and inserts `init()` if
/// absent using a single binary search.
#locals(init)
pub fn[K : Compare, V] SortedFlatMap::get_or_init(
  self : SortedFlatMap[K, V],
  key : K,
  init : () -> V raise?,
) -> V raise? {
  let pos = sorted_search(self.keys_arr, self.len, key)
  if pos >= 0 {
    self.vals_arr.unsafe_get(pos)
  } else {
    let v0 = self.ver
    let val = init()
    if self.ver == v0 {
      self.insert_at(-(pos + 1), key, val)
    } else {
      ignore(self.set(key, val))
    }
    val
  }
}

///|
/// Atomically inspects, inserts, updates, or removes `key` using a single
/// binary search (inspired by OCaml Jane Street `Core` `Map.change`).
#locals(f)
pub fn[K : Compare, V] SortedFlatMap::change(
  self : SortedFlatMap[K, V],
  key : K,
  f : (V?) -> V? raise?,
) -> Unit raise? {
  let pos = sorted_search(self.keys_arr, self.len, key)
  let v0 = self.ver
  if pos >= 0 {
    match f(Some(self.vals_arr.unsafe_get(pos))) {
      Some(val) =>
        if self.ver == v0 {
          self.vals_arr.unsafe_set(pos, val)
        } else {
          ignore(self.set(key, val))
        }
      None =>
        if self.ver == v0 {
          ignore(self.remove_at(pos))
        } else {
          ignore(self.remove(key))
        }
    }
  } else if f(None) is Some(val) {
    if self.ver == v0 {
      self.insert_at(-(pos + 1), key, val)
    } else {
      ignore(self.set(key, val))
    }
  }
}

///|
/// Removes `key` (`O(n)` shift) and returns its value, or `None` if absent.
pub fn[K : Compare, V] SortedFlatMap::remove(
  self : SortedFlatMap[K, V],
  key : K,
) -> V? {
  let pos = sorted_search(self.keys_arr, self.len, key)
  if pos >= 0 {
    Some(self.remove_at(pos))
  } else {
    None
  }
}

///|
/// Returns the minimum `(key, value)` pair in `O(1)` time, or `None` if empty.
pub fn[K, V] SortedFlatMap::min(self : SortedFlatMap[K, V]) -> (K, V)? {
  guard self.len > 0 else { None }
  Some((self.keys_arr.unsafe_get(0), self.vals_arr.unsafe_get(0)))
}

///|
/// Returns the maximum `(key, value)` pair in `O(1)` time, or `None` if empty.
pub fn[K, V] SortedFlatMap::max(self : SortedFlatMap[K, V]) -> (K, V)? {
  let n = self.len
  guard n > 0 else { None }
  Some((self.keys_arr.unsafe_get(n - 1), self.vals_arr.unsafe_get(n - 1)))
}

///|
/// Removes all entries while preserving the last capacity hint for subsequent
/// inserts.
pub fn[K, V] SortedFlatMap::clear(self : SortedFlatMap[K, V]) -> Unit {
  self.truncate_to(0)
}

///|
/// Retains only entries for which `pred(key, value)` returns `true` in `O(n)`
/// time via single-pass in-place compaction.
#locals(pred)
pub fn[K, V] SortedFlatMap::retain(
  self : SortedFlatMap[K, V],
  pred : (K, V) -> Bool raise?,
) -> Unit raise? {
  let orig_len = self.len
  let mut write = 0
  let mut cur = 0
  errdefer (if write != cur {
    for i in cur..<orig_len {
      self.keys_arr.unsafe_set(write, self.keys_arr.unsafe_get(i))
      self.vals_arr.unsafe_set(write, self.vals_arr.unsafe_get(i))
      write += 1
    }
    self.truncate_to(write)
  })
  for read in 0..<orig_len {
    cur = read
    let k = self.keys_arr.unsafe_get(read)
    let v = self.vals_arr.unsafe_get(read)
    if pred(k, v) {
      if write != read {
        self.keys_arr.unsafe_set(write, k)
        self.vals_arr.unsafe_set(write, v)
      }
      write += 1
    }
  }
  self.truncate_to(write)
}

///|
/// Removes every entry for which `pred(key, value)` returns `true` in `O(n)`
/// time and appends removed `(key, value)` pairs in ascending order into `dst`.
#locals(pred)
pub fn[K, V] SortedFlatMap::extract_if(
  self : SortedFlatMap[K, V],
  pred : (K, V) -> Bool raise?,
  dst : Array[(K, V)],
) -> Unit raise? {
  let orig_len = self.len
  let mut write = 0
  let mut cur = 0
  errdefer (if write != cur {
    for i in cur..<orig_len {
      self.keys_arr.unsafe_set(write, self.keys_arr.unsafe_get(i))
      self.vals_arr.unsafe_set(write, self.vals_arr.unsafe_get(i))
      write += 1
    }
    self.truncate_to(write)
  })
  for read in 0..<orig_len {
    cur = read
    let k = self.keys_arr.unsafe_get(read)
    let v = self.vals_arr.unsafe_get(read)
    if pred(k, v) {
      dst.push((k, v))
    } else {
      if write != read {
        self.keys_arr.unsafe_set(write, k)
        self.vals_arr.unsafe_set(write, v)
      }
      write += 1
    }
  }
  self.truncate_to(write)
}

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
  let keys = self.keys_arr
  let vals = self.vals_arr
  let mut idx = start
  Iter2(
    Iter(
      fn() {
        guard idx < end else { None }
        let cur = idx
        idx += 1
        Some((keys.unsafe_get(cur), vals.unsafe_get(cur)))
      },
      size_hint=hint,
    ),
  )
}

///|
/// Iterates over all `(key, value)` pairs in ascending key order.
pub fn[K, V] SortedFlatMap::iter(self : SortedFlatMap[K, V]) -> Iter[(K, V)] {
  let keys = self.keys_arr
  let vals = self.vals_arr
  let len = self.len
  let mut i = 0
  Iter(
    fn() {
      guard i < len else { None }
      let cur = i
      i += 1
      Some((keys.unsafe_get(cur), vals.unsafe_get(cur)))
    },
    size_hint=len,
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
  let keys = self.keys_arr
  let len = self.len
  let mut i = 0
  Iter(
    fn() {
      guard i < len else { None }
      let cur = i
      i += 1
      Some(keys.unsafe_get(cur))
    },
    size_hint=len,
  )
}

///|
/// Iterates over all values in ascending key order.
pub fn[K, V] SortedFlatMap::values(self : SortedFlatMap[K, V]) -> Iter[V] {
  let vals = self.vals_arr
  let len = self.len
  let mut i = 0
  Iter(
    fn() {
      guard i < len else { None }
      let cur = i
      i += 1
      Some(vals.unsafe_get(cur))
    },
    size_hint=len,
  )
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
  let keys = self.keys_arr
  let vals = self.vals_arr
  for i in start..<end {
    dst.push((keys.unsafe_get(i), vals.unsafe_get(i)))
  }
}

///|
/// Visits every `(key, value)` entry in ascending key order without allocating
/// an iterator.
#locals(f)
pub fn[K, V] SortedFlatMap::each(
  self : SortedFlatMap[K, V],
  f : (K, V) -> Unit raise?,
) -> Unit raise? {
  let keys = self.keys_arr
  let vals = self.vals_arr
  let len = self.len
  for i in 0..<len {
    f(keys.unsafe_get(i), vals.unsafe_get(i))
  }
}

///|
fn[K, V] sorted_flat_map_append_to(
  src : SortedFlatMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  guard src.len > 0 else { return }
  dst.reserve_capacity(dst.length() + src.len)
  let keys = src.keys_arr
  let vals = src.vals_arr
  for i in 0..<src.len {
    dst.push((keys.unsafe_get(i), vals.unsafe_get(i)))
  }
}

///|
/// Appends all `(key, value)` pairs in ascending key order into `dst`
/// (Go-style caller-buffer reuse).
pub fn[K, V] SortedFlatMap::append_to(
  self : SortedFlatMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  sorted_flat_map_append_to(self, dst)
}

///|
/// Moves all `(key, value)` pairs in ascending key order into `dst` and clears
/// the map.
pub fn[K, V] SortedFlatMap::drain_into(
  self : SortedFlatMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  sorted_flat_map_append_to(self, dst)
  self.clear()
}

///|
/// Collects all `(key, value)` pairs in ascending key order into a fresh `Array`.
pub fn[K, V] SortedFlatMap::to_array(
  self : SortedFlatMap[K, V],
) -> Array[(K, V)] {
  let out : Array[(K, V)] = Array(capacity=self.len)
  self.append_to(out)
  out
}

///|
pub impl[K, V] Default for SortedFlatMap[K, V] with fn default() {
  SortedFlatMap::empty()
}

///|
pub impl[K : Eq, V : Eq] Eq for SortedFlatMap[K, V] with fn equal(self, other) {
  guard self.len == other.len else { false }
  for i in 0..<self.len {
    if self.keys_arr.unsafe_get(i) != other.keys_arr.unsafe_get(i) ||
      self.vals_arr.unsafe_get(i) != other.vals_arr.unsafe_get(i) {
      return false
    }
  }
  true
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
