// SAFETY NOTE
// `IndexMap[K, V]` separates dense contiguous entry storage (`keys_buf`,
// `vals_buf` as `UninitializedArray`, `hashes_buf` as `FixedArray[UInt32]`,
// valid for indices `0..<len <= entry_cap`) from a sparse SwissTable index
// (`ctrl : FixedArray[Byte]` of length `bucket_cap + GROUP_WIDTH` with a
// 16-byte mirror tail on SIMD targets, and `indices : FixedArray[Int32]` of
// length `bucket_cap` mapping sparse buckets to dense indices `0..<len`).
// Every live dense entry `0..<len` has exactly one full `ctrl` byte (`0x00..0x7F`)
// in the sparse table, and at least one `CTRL_EMPTY` byte exists in every
// non-empty table (proved by `index_max_load`), guaranteeing probe termination.

///|
/// An insertion-ordered hash map combining dense contiguous `SoA` entry arrays
/// with a sparse SwissTable index (`V128` 16-way probing on `wasm`/`native`,
/// H2-tagged scalar linear probing on `wasm-gc`/`js`).
///
/// Inspired by Rust `indexmap`, Python 3.7+ `dict`, Zig `std.ArrayHashMap`,
/// Abseil SwissTable, OCaml Jane Street `Core` (`change`), and Go's
/// `Append`-into-destination pattern (`append_to`/`drain_into`):
/// - `O(1)` amortized key lookup, insertion, `swap_remove`, and `pop`;
/// - `O(1)` dense index access (`get_index`, `set_index`, `first`, `last`);
/// - Cache-friendly flat array iteration (`iter`, `each`, `append_to`) without
///   linked-list pointer chasing;
/// - Stable in-place ordering (`sort_keys`, `sort_by`) with `O(n)` sparse index
///   rebuild using cached hashes;
/// - Explicit `swap_remove` (`O(1)`) vs `shift_remove` (`O(n)` order-preserving).
///
/// Keys must satisfy consistent `Eq` and `Hash` contracts (`a == b` implies
/// `a.hash() == b.hash()`).
///
/// # Example
/// ```mbt check
/// test {
///   let m = @index_map.IndexMap([("b", 2), ("a", 1), ("c", 3)])
///   assert_eq(m.get_index(0), Some(("b", 2)))
///   assert_eq(m.get_index_of("a"), Some(1))
///   m.sort_keys()
///   assert_eq(m.to_array(), [("a", 1), ("b", 2), ("c", 3)])
///   assert_eq(m.swap_remove("a"), Some(1))
///   assert_eq(m.to_array(), [("c", 3), ("b", 2)])
/// }
/// ```
pub struct IndexMap[K, V] {
  priv mut ctrl : FixedArray[Byte]
  priv mut indices : FixedArray[Int32]
  priv mut bucket_cap : Int32
  priv mut mask : Int32
  priv mut growth_left : Int32
  priv mut keys_buf : UninitializedArray[K]
  priv mut vals_buf : UninitializedArray[V]
  priv mut hashes_buf : FixedArray[UInt32]
  priv mut entry_cap : Int32
  priv mut len : Int32
  priv mut ever_erased : Bool
  priv mut ver : Int32
}

///|
/// Creates an empty `IndexMap` preallocated for `capacity` entries without
/// requiring `Eq` or `Hash` trait bounds.
fn[K, V] IndexMap::empty_with_cap(capacity : Int32) -> IndexMap[K, V] {
  let m = IndexMap::{
    ctrl: [],
    indices: [],
    bucket_cap: 0,
    mask: 0,
    growth_left: 0,
    keys_buf: UninitializedArray::make(0),
    vals_buf: UninitializedArray::make(0),
    hashes_buf: [],
    entry_cap: 0,
    len: 0,
    ever_erased: false,
    ver: 0,
  }
  if capacity > 0 {
    m.reserve(capacity)
  }
  m
}

///|
/// Creates an `IndexMap` initialized from `entries` with optional preallocated
/// capacity for at least `capacity` entries.
#alias(from_array)
pub fn[K : Eq + Hash, V] IndexMap::IndexMap(
  entries : ArrayView[(K, V)],
  capacity~ : Int32 = 0,
) -> IndexMap[K, V] {
  let req = if entries.length() > capacity {
    entries.length()
  } else {
    capacity
  }
  let m = IndexMap::empty_with_cap(req)
  for i in 0..<entries.length() {
    let (k, v) = entries[i]
    ignore(m.set(k, v))
  }
  m
}

///|
/// Builds an `IndexMap` by consuming `(K, V)` pairs from `iter`.
pub fn[K : Eq + Hash, V] IndexMap::from_iter(
  iter : Iter[(K, V)],
) -> IndexMap[K, V] {
  let m : IndexMap[K, V] = IndexMap([])
  for pair in iter {
    ignore(m.set(pair.0, pair.1))
  }
  m
}

///|
/// Returns the number of entries currently stored in `O(1)` time.
#inline
pub fn[K, V] IndexMap::length(self : IndexMap[K, V]) -> Int32 {
  self.len
}

///|
/// Returns `true` if `length() == 0`.
#inline
pub fn[K, V] IndexMap::is_empty(self : IndexMap[K, V]) -> Bool {
  self.len == 0
}

///|
/// Returns the current sparse bucket capacity (`0`, or a power of two `>= 16`).
#inline
pub fn[K, V] IndexMap::capacity(self : IndexMap[K, V]) -> Int32 {
  self.bucket_cap
}

///|
/// Rebuilds the sparse index to `new_bucket_cap` (a power of two `>= 16`) from
/// the dense `hashes_buf[0..<len]` without re-hashing keys.
#inline(never)
fn[K, V] IndexMap::rehash_sparse(
  self : IndexMap[K, V],
  new_bucket_cap : Int32,
) -> Unit {
  self.ctrl = FixedArray::make(new_bucket_cap + GROUP_WIDTH, CTRL_EMPTY)
  self.indices = FixedArray::make(new_bucket_cap, 0)
  self.bucket_cap = new_bucket_cap
  self.mask = new_bucket_cap - 1
  let hashes = self.hashes_buf
  let indices = self.indices
  let len = self.len
  for i in 0..<len {
    let h = hashes.unsafe_get(i)
    let b = self.find_insert_bucket(h)
    self.set_ctrl(b, h2_tag(h))
    indices.unsafe_set(b, i)
  }
  self.growth_left = index_max_load(new_bucket_cap) - len
  self.ever_erased = false
  self.ver += 1
}

///|
/// Rebuilds the sparse index in place with the current `bucket_cap` (clearing
/// tombstones or refreshing indices after sorting/compacting). Caller must
/// ensure `self.bucket_cap > 0`.
#inline(never)
fn[K, V] IndexMap::rebuild_sparse_in_place(self : IndexMap[K, V]) -> Unit {
  self.ctrl.fill(CTRL_EMPTY)
  let hashes = self.hashes_buf
  let indices = self.indices
  let len = self.len
  for i in 0..<len {
    let h = hashes.unsafe_get(i)
    let b = self.find_insert_bucket(h)
    self.set_ctrl(b, h2_tag(h))
    indices.unsafe_set(b, i)
  }
  self.growth_left = index_max_load(self.bucket_cap) - len
  self.ever_erased = false
  self.ver += 1
}

///|
/// Grows the dense SoA entry arrays (`keys_buf`, `vals_buf`, `hashes_buf`) to
/// hold at least `min_needed` entries.
#inline(never)
fn[K, V] IndexMap::grow_dense(
  self : IndexMap[K, V],
  min_needed : Int32,
) -> Unit {
  let new_cap = index_dense_next_cap(self.entry_cap, min_needed)
  let new_keys : UninitializedArray[K] = UninitializedArray::make(new_cap)
  let new_vals : UninitializedArray[V] = UninitializedArray::make(new_cap)
  let new_hashes = FixedArray::make(new_cap, 0U)
  let old_keys = self.keys_buf
  let old_vals = self.vals_buf
  let old_hashes = self.hashes_buf
  let len = self.len
  for i in 0..<len {
    new_keys.unsafe_set(i, old_keys.unsafe_get(i))
    new_vals.unsafe_set(i, old_vals.unsafe_get(i))
    new_hashes.unsafe_set(i, old_hashes.unsafe_get(i))
  }
  self.keys_buf = new_keys
  self.vals_buf = new_vals
  self.hashes_buf = new_hashes
  self.entry_cap = new_cap
}

///|
/// Ensures room for at least `additional` new entries without reallocating.
pub fn[K, V] IndexMap::reserve(
  self : IndexMap[K, V],
  additional : Int32,
) -> Unit {
  guard additional > 0 else { return }
  let needed = index_reserve_target(self.len, additional)
  if needed > self.entry_cap {
    self.grow_dense(needed)
  }
  let target_buckets = index_next_pow2_cap(needed)
  if target_buckets > self.bucket_cap {
    self.rehash_sparse(target_buckets)
  } else if needed - self.len > self.growth_left {
    self.rebuild_sparse_in_place()
  }
}

///|
/// Compacts sparse bucket and dense entry storage to the smallest valid size
/// that fits `length()`.
pub fn[K, V] IndexMap::shrink_to_fit(self : IndexMap[K, V]) -> Unit {
  if self.len == 0 {
    self.ctrl = []
    self.indices = []
    self.bucket_cap = 0
    self.mask = 0
    self.growth_left = 0
    self.keys_buf = UninitializedArray::make(0)
    self.vals_buf = UninitializedArray::make(0)
    self.hashes_buf = []
    self.entry_cap = 0
    self.ever_erased = false
    self.ver += 1
    return
  }
  let target_buckets = index_next_pow2_cap(self.len)
  if target_buckets < self.bucket_cap {
    self.rehash_sparse(target_buckets)
  }
  if self.entry_cap > self.len {
    let new_cap = self.len
    let new_keys : UninitializedArray[K] = UninitializedArray::make(new_cap)
    let new_vals : UninitializedArray[V] = UninitializedArray::make(new_cap)
    let new_hashes = FixedArray::make(new_cap, 0U)
    for i in 0..<new_cap {
      new_keys.unsafe_set(i, self.keys_buf.unsafe_get(i))
      new_vals.unsafe_set(i, self.vals_buf.unsafe_get(i))
      new_hashes.unsafe_set(i, self.hashes_buf.unsafe_get(i))
    }
    self.keys_buf = new_keys
    self.vals_buf = new_vals
    self.hashes_buf = new_hashes
    self.entry_cap = new_cap
    self.ver += 1
  }
}

///|
/// Removes all entries in `O(bucket_cap)` time while retaining allocated
/// capacity and releasing stored key/value references for GC.
pub fn[K, V] IndexMap::clear(self : IndexMap[K, V]) -> Unit {
  if self.bucket_cap > 0 {
    self.ctrl.fill(CTRL_EMPTY)
    self.keys_buf = UninitializedArray::make(self.entry_cap)
    self.vals_buf = UninitializedArray::make(self.entry_cap)
    self.len = 0
    self.growth_left = index_max_load(self.bucket_cap)
    self.ever_erased = false
    self.ver += 1
  }
}

///|
/// Ensures the sparse table can accept a new entry in an `EMPTY` bucket
/// (either by clearing tombstones in place or doubling `bucket_cap`).
fn[K, V] IndexMap::ensure_insert_capacity(self : IndexMap[K, V]) -> Unit {
  if self.bucket_cap == 0 {
    self.rehash_sparse(16)
  } else {
    let next_cap = index_next_bucket_cap(self.bucket_cap, self.len)
    if next_cap == self.bucket_cap {
      self.rebuild_sparse_in_place()
    } else {
      self.rehash_sparse(next_cap)
    }
  }
}

///|
/// Erases sparse bucket `bucket` using `CTRL_EMPTY` when safe or `CTRL_DELETED`
/// otherwise.
#inline
fn[K, V] IndexMap::erase_sparse_bucket(
  self : IndexMap[K, V],
  bucket : Int32,
) -> Unit {
  self.ever_erased = true
  if self.can_erase_to_empty(bucket) {
    self.set_ctrl(bucket, CTRL_EMPTY)
    self.growth_left += 1
  } else {
    self.set_ctrl(bucket, CTRL_DELETED)
  }
}

///|
/// Appends a new `(key, value, h)` entry at dense index `len` and links sparse
/// bucket `dst_bucket` to it (growing sparse/dense buffers if needed).
fn[K, V] IndexMap::insert_new_at_bucket(
  self : IndexMap[K, V],
  key : K,
  value : V,
  h : UInt32,
  dst_bucket : Int32,
) -> Int32 {
  let idx = self.len
  if idx == self.entry_cap {
    self.grow_dense(idx + 1)
  }
  let mut bucket = dst_bucket
  let is_empty = self.ctrl.unsafe_get(bucket) == CTRL_EMPTY
  if is_empty && self.growth_left == 0 {
    self.ensure_insert_capacity()
    bucket = self.find_insert_bucket(h)
  }
  if self.ctrl.unsafe_get(bucket) == CTRL_EMPTY {
    self.growth_left -= 1
  }
  self.keys_buf.unsafe_set(idx, key)
  self.vals_buf.unsafe_set(idx, value)
  self.hashes_buf.unsafe_set(idx, h)
  self.set_ctrl(bucket, h2_tag(h))
  self.indices.unsafe_set(bucket, idx)
  self.len = idx + 1
  self.ver += 1
  idx
}

///|
/// Returns `true` if `key` is present in `O(1)` amortized time.
pub fn[K : Eq + Hash, V] IndexMap::contains(
  self : IndexMap[K, V],
  key : K,
) -> Bool {
  guard self.len > 0 else { false }
  let h = Hash::hash(key).reinterpret_as_uint()
  self.find_bucket(key, h) >= 0
}

///|
/// Looks up `key` in `O(1)` amortized time, returning its value or `None`.
pub fn[K : Eq + Hash, V] IndexMap::get(self : IndexMap[K, V], key : K) -> V? {
  guard self.len > 0 else { None }
  let h = Hash::hash(key).reinterpret_as_uint()
  let pos0 = h1_index(h, self.mask)
  let tag = h2_tag(h)
  let c0 = self.ctrl.unsafe_get(pos0)
  if c0 == tag {
    let di0 = self.indices.unsafe_get(pos0)
    if self.keys_buf.unsafe_get(di0) == key {
      return Some(self.vals_buf.unsafe_get(di0))
    }
  } else if c0 == CTRL_EMPTY && !self.ever_erased {
    return None
  }
  let b = self.find_bucket(key, h)
  guard b >= 0 else { None }
  Some(self.vals_buf.unsafe_get(self.indices.unsafe_get(b)))
}

///|
/// Returns the dense index (`0 <= i < length()`) of `key`, or `None` if absent.
pub fn[K : Eq + Hash, V] IndexMap::get_index_of(
  self : IndexMap[K, V],
  key : K,
) -> Int32? {
  guard self.len > 0 else { None }
  let h = Hash::hash(key).reinterpret_as_uint()
  let b = self.find_bucket(key, h)
  guard b >= 0 else { None }
  Some(self.indices.unsafe_get(b))
}

///|
/// Looks up `key` and returns `(dense_index, key, value)`, or `None` if absent.
pub fn[K : Eq + Hash, V] IndexMap::get_full(
  self : IndexMap[K, V],
  key : K,
) -> (Int32, K, V)? {
  guard self.len > 0 else { None }
  let h = Hash::hash(key).reinterpret_as_uint()
  let b = self.find_bucket(key, h)
  guard b >= 0 else { None }
  let di = self.indices.unsafe_get(b)
  Some((di, self.keys_buf.unsafe_get(di), self.vals_buf.unsafe_get(di)))
}

///|
/// Returns the `(key, value)` entry at dense index `index` in `O(1)` time, or
/// `None` if `index < 0` or `index >= length()`.
#inline
pub fn[K, V] IndexMap::get_index(
  self : IndexMap[K, V],
  index : Int32,
) -> (K, V)? {
  guard index >= 0 && index < self.len else { None }
  Some((self.keys_buf.unsafe_get(index), self.vals_buf.unsafe_get(index)))
}

///|
/// Overwrites the value at dense index `index` in `O(1)` time, returning the
/// previous value or `None` if `index` is out of bounds.
#owned(value)
pub fn[K, V] IndexMap::set_index(
  self : IndexMap[K, V],
  index : Int32,
  value : V,
) -> V? {
  guard index >= 0 && index < self.len else { None }
  let old = self.vals_buf.unsafe_get(index)
  self.vals_buf.unsafe_set(index, value)
  Some(old)
}

///|
/// Returns the first `(key, value)` entry in `O(1)` time, or `None` if empty.
#inline
pub fn[K, V] IndexMap::first(self : IndexMap[K, V]) -> (K, V)? {
  guard self.len > 0 else { None }
  Some((self.keys_buf.unsafe_get(0), self.vals_buf.unsafe_get(0)))
}

///|
/// Returns the last `(key, value)` entry in `O(1)` time, or `None` if empty.
#inline
pub fn[K, V] IndexMap::last(self : IndexMap[K, V]) -> (K, V)? {
  guard self.len > 0 else { None }
  let last = self.len - 1
  Some((self.keys_buf.unsafe_get(last), self.vals_buf.unsafe_get(last)))
}

///|
/// Inserts or updates `(key, value)` in `O(1)` amortized time, returning
/// `(dense_index, previous_value?)`.
pub fn[K : Eq + Hash, V] IndexMap::insert_full(
  self : IndexMap[K, V],
  key : K,
  value : V,
) -> (Int32, V?) {
  let h = Hash::hash(key).reinterpret_as_uint()
  if self.bucket_cap == 0 {
    self.ensure_insert_capacity()
    let b = self.find_insert_bucket(h)
    let idx = self.insert_new_at_bucket(key, value, h, b)
    return (idx, None)
  }
  let res = self.find_or_prepare_insert(key, h)
  if res >= 0 {
    let di = self.indices.unsafe_get(res)
    let old = self.vals_buf.unsafe_get(di)
    self.vals_buf.unsafe_set(di, value)
    (di, Some(old))
  } else {
    let dst_b = -(res + 1)
    let idx = self.insert_new_at_bucket(key, value, h, dst_b)
    (idx, None)
  }
}

///|
/// Inserts or updates `(key, value)` in `O(1)` amortized time, returning the
/// previous value if `key` was already present (preserving its dense index).
#owned(key, value)
pub fn[K : Eq + Hash, V] IndexMap::set(
  self : IndexMap[K, V],
  key : K,
  value : V,
) -> V? {
  let h = Hash::hash(key).reinterpret_as_uint()
  if self.bucket_cap == 0 {
    self.ensure_insert_capacity()
    let b = self.find_insert_bucket(h)
    ignore(self.insert_new_at_bucket(key, value, h, b))
    return None
  }
  let pos0 = h1_index(h, self.mask)
  let tag = h2_tag(h)
  let c0 = self.ctrl.unsafe_get(pos0)
  if c0 == CTRL_EMPTY && !self.ever_erased {
    let idx = self.len
    if idx < self.entry_cap && self.growth_left > 0 {
      self.keys_buf.unsafe_set(idx, key)
      self.vals_buf.unsafe_set(idx, value)
      self.hashes_buf.unsafe_set(idx, h)
      self.set_ctrl(pos0, tag)
      self.indices.unsafe_set(pos0, idx)
      self.growth_left -= 1
      self.len = idx + 1
      self.ver += 1
      return None
    }
    ignore(self.insert_new_at_bucket(key, value, h, pos0))
    return None
  }
  if c0 == tag {
    let di0 = self.indices.unsafe_get(pos0)
    if self.keys_buf.unsafe_get(di0) == key {
      let old = self.vals_buf.unsafe_get(di0)
      self.vals_buf.unsafe_set(di0, value)
      return Some(old)
    }
  }
  let res = self.find_or_prepare_insert(key, h)
  if res >= 0 {
    let di = self.indices.unsafe_get(res)
    let old = self.vals_buf.unsafe_get(di)
    self.vals_buf.unsafe_set(di, value)
    Some(old)
  } else {
    let dst_b = -(res + 1)
    ignore(self.insert_new_at_bucket(key, value, h, dst_b))
    None
  }
}

///|
/// Returns the existing value for `key`, or computes `init()`, inserts it at the
/// end of the map, and returns it.
#locals(init)
pub fn[K : Eq + Hash, V] IndexMap::get_or_init(
  self : IndexMap[K, V],
  key : K,
  init : () -> V raise?,
) -> V raise? {
  match self.get(key) {
    Some(v) => v
    None => {
      let v = init()
      ignore(self.set(key, v))
      v
    }
  }
}

///|
/// Internal `O(1)` swap-remove given an already-located sparse `bucket` and
/// dense index `di`.
fn[K, V] IndexMap::swap_remove_at(
  self : IndexMap[K, V],
  bucket : Int32,
  di : Int32,
) -> Unit {
  self.erase_sparse_bucket(bucket)
  let last = self.len - 1
  self.len = last
  self.ver += 1
  if di < last {
    let last_h = self.hashes_buf.unsafe_get(last)
    let last_b = self.find_bucket_by_dense_idx(last, last_h)
    self.keys_buf.unsafe_set(di, self.keys_buf.unsafe_get(last))
    self.vals_buf.unsafe_set(di, self.vals_buf.unsafe_get(last))
    self.hashes_buf.unsafe_set(di, last_h)
    self.indices.unsafe_set(last_b, di)
  }
}

///|
/// Internal `O(n)` order-preserving shift-remove given an already-located
/// sparse `bucket` and dense index `di`.
fn[K, V] IndexMap::shift_remove_at(
  self : IndexMap[K, V],
  bucket : Int32,
  di : Int32,
) -> Unit {
  let new_len = self.len - 1
  let keys = self.keys_buf
  let vals = self.vals_buf
  let hashes = self.hashes_buf
  for i in di..<new_len {
    keys.unsafe_set(i, keys.unsafe_get(i + 1))
    vals.unsafe_set(i, vals.unsafe_get(i + 1))
    hashes.unsafe_set(i, hashes.unsafe_get(i + 1))
  }
  self.len = new_len
  self.ver += 1
  let moved = new_len - di
  if moved * 2 >= self.bucket_cap {
    self.rebuild_sparse_in_place()
  } else {
    self.erase_sparse_bucket(bucket)
    let indices = self.indices
    for i in di..<new_len {
      let h = hashes.unsafe_get(i)
      let b = self.find_bucket_by_dense_idx(i + 1, h)
      indices.unsafe_set(b, i)
    }
  }
}

///|
/// Single-lookup four-state atomic transition modeled after OCaml Jane Street
/// `Core` `change(k, (V?) -> V?)`:
/// - `None -> None`: no-op;
/// - `None -> Some(v)`: appends `(k, v)`;
/// - `Some(v) -> Some(v2)`: updates in place (preserving dense index);
/// - `Some(v) -> None`: removes `k` in `O(1)` time (swap-remove).
#locals(f)
pub fn[K : Eq + Hash, V] IndexMap::change(
  self : IndexMap[K, V],
  key : K,
  f : (V?) -> V? raise?,
) -> Unit raise? {
  let h = Hash::hash(key).reinterpret_as_uint()
  let res = if self.bucket_cap == 0 {
    -1
  } else {
    self.find_or_prepare_insert(key, h)
  }
  let v0 = self.ver
  if res >= 0 {
    let di = self.indices.unsafe_get(res)
    let old_v = self.vals_buf.unsafe_get(di)
    match f(Some(old_v)) {
      Some(new_v) =>
        if self.ver == v0 {
          self.vals_buf.unsafe_set(di, new_v)
        } else {
          ignore(self.set(key, new_v))
        }
      None =>
        if self.ver == v0 {
          self.swap_remove_at(res, di)
        } else {
          ignore(self.swap_remove(key))
        }
    }
  } else if f(None) is Some(new_v) {
    if self.ver == v0 && self.bucket_cap > 0 {
      ignore(self.insert_new_at_bucket(key, new_v, h, -(res + 1)))
    } else {
      ignore(self.set(key, new_v))
    }
  }
}

///|
/// Removes `key` in `O(1)` time by swapping the last entry into the vacated
/// dense slot, returning its value or `None` if absent.
///
/// Use `shift_remove` when relative insertion order must be preserved.
pub fn[K : Eq + Hash, V] IndexMap::swap_remove(
  self : IndexMap[K, V],
  key : K,
) -> V? {
  guard self.len > 0 else { None }
  let h = Hash::hash(key).reinterpret_as_uint()
  let b = self.find_bucket(key, h)
  guard b >= 0 else { None }
  let di = self.indices.unsafe_get(b)
  let old_v = self.vals_buf.unsafe_get(di)
  self.swap_remove_at(b, di)
  Some(old_v)
}

///|
/// Removes `key` in `O(n)` time while preserving the relative order of
/// remaining entries, returning its value or `None` if absent.
pub fn[K : Eq + Hash, V] IndexMap::shift_remove(
  self : IndexMap[K, V],
  key : K,
) -> V? {
  guard self.len > 0 else { None }
  let h = Hash::hash(key).reinterpret_as_uint()
  let b = self.find_bucket(key, h)
  guard b >= 0 else { None }
  let di = self.indices.unsafe_get(b)
  let old_v = self.vals_buf.unsafe_get(di)
  self.shift_remove_at(b, di)
  Some(old_v)
}

///|
/// Removes and returns the entry at dense index `index` in `O(1)` time by
/// swapping the last entry into its slot, or `None` if out of bounds.
pub fn[K, V] IndexMap::swap_remove_index(
  self : IndexMap[K, V],
  index : Int32,
) -> (K, V)? {
  guard index >= 0 && index < self.len else { None }
  let k = self.keys_buf.unsafe_get(index)
  let v = self.vals_buf.unsafe_get(index)
  let h = self.hashes_buf.unsafe_get(index)
  let b = self.find_bucket_by_dense_idx(index, h)
  self.swap_remove_at(b, index)
  Some((k, v))
}

///|
/// Removes and returns the entry at dense index `index` in `O(n)` time while
/// preserving relative order, or `None` if out of bounds.
pub fn[K, V] IndexMap::shift_remove_index(
  self : IndexMap[K, V],
  index : Int32,
) -> (K, V)? {
  guard index >= 0 && index < self.len else { None }
  let k = self.keys_buf.unsafe_get(index)
  let v = self.vals_buf.unsafe_get(index)
  let h = self.hashes_buf.unsafe_get(index)
  let b = self.find_bucket_by_dense_idx(index, h)
  self.shift_remove_at(b, index)
  Some((k, v))
}

///|
/// Removes and returns the last `(key, value)` entry in `O(1)` time while
/// preserving the order of remaining entries, or `None` if empty.
pub fn[K, V] IndexMap::pop(self : IndexMap[K, V]) -> (K, V)? {
  guard self.len > 0 else { None }
  let last = self.len - 1
  let k = self.keys_buf.unsafe_get(last)
  let v = self.vals_buf.unsafe_get(last)
  let h = self.hashes_buf.unsafe_get(last)
  let b = self.find_bucket_by_dense_idx(last, h)
  self.erase_sparse_bucket(b)
  self.len = last
  self.ver += 1
  Some((k, v))
}

///|
/// Permutes the dense arrays according to `order` (length `self.len`) and
/// rebuilds the sparse index in `O(n)` time without re-hashing keys.
fn[K, V] IndexMap::apply_order(
  self : IndexMap[K, V],
  order : Array[Int32],
) -> Unit {
  let len = self.len
  let cap = self.entry_cap
  let new_keys : UninitializedArray[K] = UninitializedArray::make(cap)
  let new_vals : UninitializedArray[V] = UninitializedArray::make(cap)
  let new_hashes = FixedArray::make(cap, 0U)
  let old_keys = self.keys_buf
  let old_vals = self.vals_buf
  let old_hashes = self.hashes_buf
  for i in 0..<len {
    let src = order[i]
    new_keys.unsafe_set(i, old_keys.unsafe_get(src))
    new_vals.unsafe_set(i, old_vals.unsafe_get(src))
    new_hashes.unsafe_set(i, old_hashes.unsafe_get(src))
  }
  self.keys_buf = new_keys
  self.vals_buf = new_vals
  self.hashes_buf = new_hashes
  self.rebuild_sparse_in_place()
}

///|
/// Stably sorts entries in ascending key order (`O(n log n)`) and rebuilds the
/// sparse index in `O(n)` time without re-hashing keys.
pub fn[K : Compare, V] IndexMap::sort_keys(self : IndexMap[K, V]) -> Unit {
  let len = self.len
  guard len > 1 else { return }
  let keys = self.keys_buf
  let order : Array[Int32] = Array::makei(len, i => i)
  order.sort_by(fn(a, b) {
    Compare::compare(keys.unsafe_get(a), keys.unsafe_get(b))
  })
  self.apply_order(order)
}

///|
/// Stably sorts entries using comparator `cmp(k1, v1, k2, v2)` (`O(n log n)`)
/// and rebuilds the sparse index in `O(n)` time without re-hashing keys.
pub fn[K, V] IndexMap::sort_by(
  self : IndexMap[K, V],
  cmp : (K, V, K, V) -> Int32,
) -> Unit {
  let len = self.len
  guard len > 1 else { return }
  let keys = self.keys_buf
  let vals = self.vals_buf
  let order : Array[Int32] = Array::makei(len, i => i)
  order.sort_by(fn(a, b) {
    cmp(
      keys.unsafe_get(a),
      vals.unsafe_get(a),
      keys.unsafe_get(b),
      vals.unsafe_get(b),
    )
  })
  self.apply_order(order)
}

///|
/// Retains entries where `pred(k, v)` returns `true` in `O(n)` time while
/// preserving relative insertion order.
#locals(pred)
pub fn[K, V] IndexMap::retain(
  self : IndexMap[K, V],
  pred : (K, V) -> Bool raise?,
) -> Unit raise? {
  let len = self.len
  guard len > 0 else { return }
  let keys = self.keys_buf
  let vals = self.vals_buf
  let hashes = self.hashes_buf
  let mut write = 0
  let mut cur = 0
  errdefer (if write != cur {
    for i in cur..<len {
      keys.unsafe_set(write, keys.unsafe_get(i))
      vals.unsafe_set(write, vals.unsafe_get(i))
      hashes.unsafe_set(write, hashes.unsafe_get(i))
      write += 1
    }
    self.len = write
    self.rebuild_sparse_in_place()
  })
  for read in 0..<len {
    cur = read
    let k = keys.unsafe_get(read)
    let v = vals.unsafe_get(read)
    if pred(k, v) {
      if write != read {
        keys.unsafe_set(write, k)
        vals.unsafe_set(write, v)
        hashes.unsafe_set(write, hashes.unsafe_get(read))
      }
      write += 1
    }
  }
  if write != len {
    self.len = write
    self.rebuild_sparse_in_place()
  }
}

///|
/// Removes entries where `pred(k, v)` returns `true` and appends them in order
/// into `dst` (`O(n)` time, preserving relative order of remaining entries).
#locals(pred)
pub fn[K, V] IndexMap::extract_if(
  self : IndexMap[K, V],
  pred : (K, V) -> Bool raise?,
  dst : Array[(K, V)],
) -> Unit raise? {
  let len = self.len
  guard len > 0 else { return }
  let keys = self.keys_buf
  let vals = self.vals_buf
  let hashes = self.hashes_buf
  let mut write = 0
  let mut cur = 0
  errdefer (if write != cur {
    for i in cur..<len {
      keys.unsafe_set(write, keys.unsafe_get(i))
      vals.unsafe_set(write, vals.unsafe_get(i))
      hashes.unsafe_set(write, hashes.unsafe_get(i))
      write += 1
    }
    self.len = write
    self.rebuild_sparse_in_place()
  })
  for read in 0..<len {
    cur = read
    let k = keys.unsafe_get(read)
    let v = vals.unsafe_get(read)
    if pred(k, v) {
      dst.push((k, v))
    } else {
      if write != read {
        keys.unsafe_set(write, k)
        vals.unsafe_set(write, v)
        hashes.unsafe_set(write, hashes.unsafe_get(read))
      }
      write += 1
    }
  }
  if write != len {
    self.len = write
    self.rebuild_sparse_in_place()
  }
}

///|
/// Visits each `(K, V)` entry in dense insertion order without iterator closure
/// allocation.
#locals(f)
pub fn[K, V] IndexMap::each(
  self : IndexMap[K, V],
  f : (K, V) -> Unit raise?,
) -> Unit raise? {
  let keys = self.keys_buf
  let vals = self.vals_buf
  let len = self.len
  for i in 0..<len {
    f(keys.unsafe_get(i), vals.unsafe_get(i))
  }
}

///|
fn[K, V] index_map_append_to(src : IndexMap[K, V], dst : Array[(K, V)]) -> Unit {
  let len = src.len
  guard len > 0 else { return }
  dst.reserve_capacity(dst.length() + len)
  let keys = src.keys_buf
  let vals = src.vals_buf
  for i in 0..<len {
    dst.push((keys.unsafe_get(i), vals.unsafe_get(i)))
  }
}

///|
/// Appends entries in dense order into `dst` (Go-style caller-buffer reuse).
pub fn[K, V] IndexMap::append_to(
  self : IndexMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  index_map_append_to(self, dst)
}

///|
/// Moves entries in dense order into `dst` and clears the map while retaining
/// allocated capacity.
pub fn[K, V] IndexMap::drain_into(
  self : IndexMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  index_map_append_to(self, dst)
  self.clear()
}

///|
/// Returns entries in dense order as a fresh `Array[(K, V)]`.
pub fn[K, V] IndexMap::to_array(self : IndexMap[K, V]) -> Array[(K, V)] {
  let out : Array[(K, V)] = Array(capacity=self.len)
  self.append_to(out)
  out
}

///|
/// Returns a lazy iterator yielding `(K, V)` pairs in dense order.
pub fn[K, V] IndexMap::iter(self : IndexMap[K, V]) -> Iter[(K, V)] {
  let mut i = 0
  let len = self.len
  let keys = self.keys_buf
  let vals = self.vals_buf
  Iter(
    fn() {
      guard i < len else { None }
      let res = (keys.unsafe_get(i), vals.unsafe_get(i))
      i += 1
      Some(res)
    },
    size_hint=len,
  )
}

///|
/// Returns a lazy key-value iterator yielding entries in dense order.
pub fn[K, V] IndexMap::iter2(self : IndexMap[K, V]) -> Iter2[K, V] {
  Iter2(self.iter())
}

///|
/// Returns a lazy iterator yielding keys in dense order.
pub fn[K, V] IndexMap::keys(self : IndexMap[K, V]) -> Iter[K] {
  let mut i = 0
  let len = self.len
  let keys = self.keys_buf
  Iter(
    fn() {
      guard i < len else { None }
      let res = keys.unsafe_get(i)
      i += 1
      Some(res)
    },
    size_hint=len,
  )
}

///|
/// Returns a lazy iterator yielding values in dense order.
pub fn[K, V] IndexMap::values(self : IndexMap[K, V]) -> Iter[V] {
  let mut i = 0
  let len = self.len
  let vals = self.vals_buf
  Iter(
    fn() {
      guard i < len else { None }
      let res = vals.unsafe_get(i)
      i += 1
      Some(res)
    },
    size_hint=len,
  )
}

///|
pub impl[K, V] Default for IndexMap[K, V] with fn default() {
  IndexMap::empty_with_cap(0)
}

///|
/// Order-independent key-value equality (matching Rust `indexmap`, Python
/// `dict`, and `core/Map`): two `IndexMap`s are equal iff they contain the same
/// length and identical value for each key.
pub impl[K : Eq, V : Eq] Eq for IndexMap[K, V] with fn equal(self, other) {
  guard self.len == other.len else { false }
  let keys = self.keys_buf
  let vals = self.vals_buf
  let hashes = self.hashes_buf
  let len = self.len
  for i in 0..<len {
    let k = keys.unsafe_get(i)
    let b = other.find_bucket(k, hashes.unsafe_get(i))
    guard b >= 0 else { return false }
    let odi = other.indices.unsafe_get(b)
    guard vals.unsafe_get(i) == other.vals_buf.unsafe_get(odi) else {
      return false
    }
  }
  true
}

///|
pub impl[K : @debug.Debug, V : @debug.Debug] @debug.Debug for IndexMap[K, V] with fn to_repr(
  self,
) {
  @debug.Repr::opaque_("IndexMap", Repr(self.to_array()))
}
