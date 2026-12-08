// Insertion-ordered hash set backed by `IndexMap[K, Unit]`.
//
// Set algebra (`union`, `intersection`, `difference`, `is_subset`,
// `is_disjoint`) and equality (`Eq`) scan dense `keys_buf` + `hashes_buf`
// directly, reusing cached 32-bit hashes without re-hashing `K` or allocating
// iterator closures.

///|
/// An insertion-ordered indexed hash set backed by `IndexMap[K, Unit]`.
///
/// Supports `O(1)` amortized membership, insertion, `swap_remove`, `pop`, and
/// dense random index access (`get_index`, `first`, `last`), `O(n)`
/// order-preserving `shift_remove`, stable in-place `sort` / `sort_by`,
/// cache-friendly flat array iteration (`each`, `iter`, `append_to`,
/// `drain_into`), and cached-hash set algebra (`union`, `intersection`,
/// `difference`, `is_subset`, `is_disjoint`).
///
/// Elements must satisfy consistent `Eq` and `Hash` contracts (`a == b` implies
/// `a.hash() == b.hash()`).
///
/// # Example
/// ```mbt check
/// test {
///   let s = @index_map.IndexSet(["b", "a", "c", "a"])
///   assert_eq(s.length(), 3)
///   assert_eq(s.get_index(0), Some("b"))
///   s.sort()
///   assert_eq(s.to_array(), ["a", "b", "c"])
///   assert_true(s.swap_remove("a"))
///   assert_eq(s.to_array(), ["c", "b"])
/// }
/// ```
pub struct IndexSet[K] {
  // Kept `mut` so `moonc-prove` does not emit a Why3 record referencing the
  // mutable `IndexMap` struct.
  priv mut inner : IndexMap[K, Unit]
}

///|
/// Creates an `IndexSet` initialized from `values` with optional preallocated
/// capacity for at least `capacity` elements.
#alias(from_array)
pub fn[K : Eq + Hash] IndexSet::IndexSet(
  values : ArrayView[K],
  capacity~ : Int32 = 0,
) -> IndexSet[K] {
  let req = if values.length() > capacity { values.length() } else { capacity }
  let set = IndexSet::{ inner: IndexMap([], capacity=req), }
  for i in 0..<values.length() {
    ignore(set.inner.set(values[i], ()))
  }
  set
}

///|
/// Builds an `IndexSet` by consuming elements from `iter`.
pub fn[K : Eq + Hash] IndexSet::from_iter(iter : Iter[K]) -> IndexSet[K] {
  let set = IndexSet::{ inner: IndexMap([]), }
  for x in iter {
    ignore(set.inner.set(x, ()))
  }
  set
}

///|
/// Returns the number of elements in `O(1)` time.
#inline
pub fn[K] IndexSet::length(self : IndexSet[K]) -> Int32 {
  self.inner.length()
}

///|
/// Returns `true` if `length() == 0`.
#inline
pub fn[K] IndexSet::is_empty(self : IndexSet[K]) -> Bool {
  self.inner.is_empty()
}

///|
/// Returns the current sparse bucket capacity (`0`, or a power of two `>= 16`).
#inline
pub fn[K] IndexSet::capacity(self : IndexSet[K]) -> Int32 {
  self.inner.capacity()
}

///|
/// Ensures room for at least `additional` new elements without reallocating.
pub fn[K] IndexSet::reserve(self : IndexSet[K], additional : Int32) -> Unit {
  self.inner.reserve(additional)
}

///|
/// Compacts sparse bucket and dense element storage to the smallest valid size
/// that fits `length()`.
pub fn[K] IndexSet::shrink_to_fit(self : IndexSet[K]) -> Unit {
  self.inner.shrink_to_fit()
}

///|
/// Removes all elements while retaining allocated capacity.
pub fn[K] IndexSet::clear(self : IndexSet[K]) -> Unit {
  if self.inner.bucket_cap == 0 {
    self.inner = IndexMap::empty_with_cap(0)
  } else {
    self.inner.clear()
  }
}

///|
/// Returns `true` if `key` is present in `O(1)` amortized time.
#inline
pub fn[K : Eq + Hash] IndexSet::contains(self : IndexSet[K], key : K) -> Bool {
  self.inner.contains(key)
}

///|
/// Inserts `key` in `O(1)` amortized time, returning `true` if `key` was newly
/// added or `false` if already present.
#inline
pub fn[K : Eq + Hash] IndexSet::insert(self : IndexSet[K], key : K) -> Bool {
  self.inner.set(key, ()) is None
}

///|
/// Inserts `key` in `O(1)` amortized time, returning
/// `(dense_index, newly_inserted)`.
#inline
pub fn[K : Eq + Hash] IndexSet::insert_full(
  self : IndexSet[K],
  key : K,
) -> (Int32, Bool) {
  let (idx, prev) = self.inner.insert_full(key, ())
  (idx, prev is None)
}

///|
/// Returns the dense index (`0 <= i < length()`) of `key`, or `None` if absent.
#inline
pub fn[K : Eq + Hash] IndexSet::get_index_of(
  self : IndexSet[K],
  key : K,
) -> Int32? {
  self.inner.get_index_of(key)
}

///|
/// Returns the element at dense index `index` in `O(1)` time, or `None` if out
/// of bounds.
#inline
pub fn[K] IndexSet::get_index(self : IndexSet[K], index : Int32) -> K? {
  guard index >= 0 && index < self.inner.len else { None }
  Some(self.inner.keys_buf.unsafe_get(index))
}

///|
/// Returns the first element in `O(1)` time, or `None` if empty.
#inline
pub fn[K] IndexSet::first(self : IndexSet[K]) -> K? {
  guard self.inner.len > 0 else { None }
  Some(self.inner.keys_buf.unsafe_get(0))
}

///|
/// Returns the last element in `O(1)` time, or `None` if empty.
#inline
pub fn[K] IndexSet::last(self : IndexSet[K]) -> K? {
  let len = self.inner.len
  guard len > 0 else { None }
  Some(self.inner.keys_buf.unsafe_get(len - 1))
}

///|
/// Removes and returns the last element in `O(1)` time while preserving the
/// order of remaining elements, or `None` if empty.
pub fn[K] IndexSet::pop(self : IndexSet[K]) -> K? {
  match self.inner.pop() {
    Some((k, _)) => Some(k)
    None => None
  }
}

///|
/// Removes `key` in `O(1)` time by swapping the last element into its vacated
/// dense slot, returning `true` if `key` was present.
///
/// Use `shift_remove` when relative insertion order must be preserved.
#inline
pub fn[K : Eq + Hash] IndexSet::swap_remove(
  self : IndexSet[K],
  key : K,
) -> Bool {
  self.inner.swap_remove(key) is Some(_)
}

///|
/// Removes `key` in `O(1)` time (delegating to `swap_remove`). Use
/// `shift_remove` when relative insertion order must be preserved.
#inline
pub fn[K : Eq + Hash] IndexSet::remove(self : IndexSet[K], key : K) -> Bool {
  self.inner.swap_remove(key) is Some(_)
}

///|
/// Removes `key` in `O(n)` time while preserving relative insertion order,
/// returning `true` if `key` was present.
#inline
pub fn[K : Eq + Hash] IndexSet::shift_remove(
  self : IndexSet[K],
  key : K,
) -> Bool {
  self.inner.shift_remove(key) is Some(_)
}

///|
/// Removes and returns the element at dense index `index` in `O(1)` time by
/// swapping the last element into its slot, or `None` if out of bounds.
pub fn[K] IndexSet::swap_remove_index(self : IndexSet[K], index : Int32) -> K? {
  match self.inner.swap_remove_index(index) {
    Some((k, _)) => Some(k)
    None => None
  }
}

///|
/// Removes and returns the element at dense index `index` in `O(n)` time while
/// preserving relative order, or `None` if out of bounds.
pub fn[K] IndexSet::shift_remove_index(self : IndexSet[K], index : Int32) -> K? {
  match self.inner.shift_remove_index(index) {
    Some((k, _)) => Some(k)
    None => None
  }
}

///|
/// Stably sorts elements in ascending order (`O(n log n)`) and rebuilds the
/// sparse index in `O(n)` time without re-hashing elements.
pub fn[K : Compare] IndexSet::sort(self : IndexSet[K]) -> Unit {
  self.inner.sort_keys()
}

///|
/// Stably sorts elements using comparator `cmp(a, b)` (`O(n log n)`) and
/// rebuilds the sparse index in `O(n)` time without re-hashing elements.
pub fn[K] IndexSet::sort_by(self : IndexSet[K], cmp : (K, K) -> Int32) -> Unit {
  self.inner.sort_by((k1, _, k2, _) => cmp(k1, k2))
}

///|
/// Retains elements where `pred(k)` returns `true` in `O(n)` time while
/// preserving relative insertion order.
pub fn[K] IndexSet::retain(
  self : IndexSet[K],
  pred : (K) -> Bool raise?,
) -> Unit raise? {
  self.inner.retain((k, _) => pred(k))
}

///|
/// Removes elements where `pred(k)` returns `true` and appends them in order
/// into `dst` (`O(n)` time, preserving relative order of remaining elements).
pub fn[K] IndexSet::extract_if(
  self : IndexSet[K],
  pred : (K) -> Bool raise?,
  dst : Array[K],
) -> Unit raise? {
  let inner = self.inner
  let len = inner.len
  guard len > 0 else { return }
  let keys = inner.keys_buf
  let hashes = inner.hashes_buf
  let mut write = 0
  for read in 0..<len {
    let k = keys.unsafe_get(read)
    if pred(k) {
      dst.push(k)
    } else {
      if write != read {
        keys.unsafe_set(write, k)
        hashes.unsafe_set(write, hashes.unsafe_get(read))
      }
      write += 1
    }
  }
  if write != len {
    inner.len = write
    inner.rebuild_sparse_in_place()
  }
}

///|
/// Internal helper appending `(k, h)` with a precomputed hash into `self` if
/// absent (caller ensures `self.bucket_cap > 0`).
fn[K : Eq] IndexMap::insert_prehashed_unit(
  self : IndexMap[K, Unit],
  key : K,
  h : UInt32,
) -> Unit {
  let res = self.find_or_prepare_insert(key, h)
  if res < 0 {
    let dst_b = -(res + 1)
    ignore(self.insert_new_at_bucket(key, (), h, dst_b))
  }
}

///|
/// Returns a new `IndexSet` containing elements from `self` (preserving their
/// order) followed by new elements from `other` (in `other`'s order), reusing
/// cached hashes without re-hashing `K`.
pub fn[K : Eq] IndexSet::union(
  self : IndexSet[K],
  other : IndexSet[K],
) -> IndexSet[K] {
  let a = self.inner
  let b = other.inner
  let out : IndexMap[K, Unit] = IndexMap::empty_with_cap(a.len + b.len)
  let a_keys = a.keys_buf
  let a_hashes = a.hashes_buf
  for i in 0..<a.len {
    let h = a_hashes.unsafe_get(i)
    let dst_b = out.find_insert_bucket(h)
    ignore(out.insert_new_at_bucket(a_keys.unsafe_get(i), (), h, dst_b))
  }
  let b_keys = b.keys_buf
  let b_hashes = b.hashes_buf
  for i in 0..<b.len {
    out.insert_prehashed_unit(b_keys.unsafe_get(i), b_hashes.unsafe_get(i))
  }
  { inner: out, }
}

///|
/// Returns a new `IndexSet` containing elements present in both `self` and
/// `other` (preserving `self`'s order), reusing cached hashes without
/// re-hashing `K`.
pub fn[K : Eq] IndexSet::intersection(
  self : IndexSet[K],
  other : IndexSet[K],
) -> IndexSet[K] {
  let a = self.inner
  let b = other.inner
  if a.len == 0 || b.len == 0 {
    return { inner: IndexMap::empty_with_cap(0), }
  }
  let cap_hint = if a.len < b.len { a.len } else { b.len }
  let out : IndexMap[K, Unit] = IndexMap::empty_with_cap(cap_hint)
  let a_keys = a.keys_buf
  let a_hashes = a.hashes_buf
  for i in 0..<a.len {
    let k = a_keys.unsafe_get(i)
    let h = a_hashes.unsafe_get(i)
    if b.find_bucket(k, h) >= 0 {
      let dst_b = out.find_insert_bucket(h)
      ignore(out.insert_new_at_bucket(k, (), h, dst_b))
    }
  }
  { inner: out, }
}

///|
/// Returns a new `IndexSet` containing elements in `self` that are not in
/// `other` (preserving `self`'s order), reusing cached hashes without
/// re-hashing `K`.
pub fn[K : Eq] IndexSet::difference(
  self : IndexSet[K],
  other : IndexSet[K],
) -> IndexSet[K] {
  let a = self.inner
  let b = other.inner
  if a.len == 0 {
    return { inner: IndexMap::empty_with_cap(0), }
  }
  let out : IndexMap[K, Unit] = IndexMap::empty_with_cap(a.len)
  let a_keys = a.keys_buf
  let a_hashes = a.hashes_buf
  if b.len == 0 {
    for i in 0..<a.len {
      let h = a_hashes.unsafe_get(i)
      let dst_b = out.find_insert_bucket(h)
      ignore(out.insert_new_at_bucket(a_keys.unsafe_get(i), (), h, dst_b))
    }
  } else {
    for i in 0..<a.len {
      let k = a_keys.unsafe_get(i)
      let h = a_hashes.unsafe_get(i)
      if b.find_bucket(k, h) < 0 {
        let dst_b = out.find_insert_bucket(h)
        ignore(out.insert_new_at_bucket(k, (), h, dst_b))
      }
    }
  }
  { inner: out, }
}

///|
/// Returns `true` if every element of `self` is also present in `other`,
/// reusing cached hashes without re-hashing `K`.
pub fn[K : Eq] IndexSet::is_subset(
  self : IndexSet[K],
  other : IndexSet[K],
) -> Bool {
  let a = self.inner
  let b = other.inner
  guard a.len <= b.len else { false }
  let a_keys = a.keys_buf
  let a_hashes = a.hashes_buf
  for i in 0..<a.len {
    guard b.find_bucket(a_keys.unsafe_get(i), a_hashes.unsafe_get(i)) >= 0 else {
      return false
    }
  }
  true
}

///|
/// Returns `true` if `self` and `other` share no common elements, probing the
/// smaller set into the larger using cached hashes without re-hashing `K`.
pub fn[K : Eq] IndexSet::is_disjoint(
  self : IndexSet[K],
  other : IndexSet[K],
) -> Bool {
  let (small, large) = if self.inner.len <= other.inner.len {
    (self.inner, other.inner)
  } else {
    (other.inner, self.inner)
  }
  let s_keys = small.keys_buf
  let s_hashes = small.hashes_buf
  for i in 0..<small.len {
    guard large.find_bucket(s_keys.unsafe_get(i), s_hashes.unsafe_get(i)) < 0 else {
      return false
    }
  }
  true
}

///|
/// Visits each element in dense insertion order without iterator closure
/// allocation.
pub fn[K] IndexSet::each(
  self : IndexSet[K],
  f : (K) -> Unit raise?,
) -> Unit raise? {
  let keys = self.inner.keys_buf
  let len = self.inner.len
  for i in 0..<len {
    f(keys.unsafe_get(i))
  }
}

///|
/// Returns a lazy iterator yielding elements in dense insertion order.
pub fn[K] IndexSet::iter(self : IndexSet[K]) -> Iter[K] {
  self.inner.keys()
}

///|
/// Appends elements in dense order into `dst` (Go-style caller-buffer reuse).
pub fn[K] IndexSet::append_to(self : IndexSet[K], dst : Array[K]) -> Unit {
  let len = self.inner.len
  guard len > 0 else { return }
  dst.reserve_capacity(dst.length() + len)
  let keys = self.inner.keys_buf
  for i in 0..<len {
    dst.push(keys.unsafe_get(i))
  }
}

///|
/// Moves elements in dense order into `dst` and clears the set while retaining
/// allocated capacity.
pub fn[K] IndexSet::drain_into(self : IndexSet[K], dst : Array[K]) -> Unit {
  let len = self.inner.len
  if len > 0 {
    dst.reserve_capacity(dst.length() + len)
    let keys = self.inner.keys_buf
    for i in 0..<len {
      dst.push(keys.unsafe_get(i))
    }
    self.clear()
  }
}

///|
/// Returns elements in dense order as a fresh `Array[K]`.
pub fn[K] IndexSet::to_array(self : IndexSet[K]) -> Array[K] {
  let out : Array[K] = Array(capacity=self.inner.len)
  self.append_to(out)
  out
}

///|
pub impl[K] Default for IndexSet[K] with fn default() {
  { inner: IndexMap::empty_with_cap(0), }
}

///|
/// Order-independent set equality (reusing cached hashes without re-hashing).
pub impl[K : Eq] Eq for IndexSet[K] with fn equal(self, other) {
  self.inner == other.inner
}

///|
pub impl[K : @debug.Debug] @debug.Debug for IndexSet[K] with fn to_repr(self) {
  @debug.Repr::opaque_("IndexSet", Repr(self.to_array()))
}
