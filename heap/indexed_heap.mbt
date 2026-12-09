// SAFETY NOTE
// `IndexedHeap[K, P]` pairs a flat 4-ary min-heap (`keys`, `pris` as
// `UninitializedArray` of length `entry_cap`, plus `hashes` and `buckets` as
// `FixedArray[Int32]`, valid for `pos in 0..<len <= entry_cap`) with a
// `<= 50%`-load tombstone-free backward-shift open-addressing position table
// (`bucket_pos`, `bucket_hashes` of power-of-two length `bucket_cap >= 16`, or
// a 1-slot empty sentinel when `bucket_cap == 0`).
//
// BIJECTION INVARIANT
// For every live heap position `pos in 0..<len`, `b = buckets[pos]` satisfies
// `bucket_pos[b] == pos` and `bucket_hashes[b] == hashes[pos]`.
// Consequently:
// - `sift_up` and `sift_down` update the position map with one `Int32` array
//   write (`bucket_pos[b] = hole`) per shifted level — zero hashing or probing.
// - `pop()` locates the root's hash bucket in `O(1)` directly via `buckets[0]`.
// - `index_remove_bucket` maintains `buckets[pos] = hole` on every backward
//   shift before `remove_at` / `pop` reads `buckets[last]`.

///|
const EMPTY_BUCKET : Int32 = -1

///|
/// An addressable 4-ary min-priority-queue (`K -> P`) supporting `O(1)` lookup
/// and `O(log4 n)` in-place `decrease_priority`, `increase_priority`,
/// `change_priority`, `set`, `remove`, and `pop`.
///
/// Inspired by Java Sedgewick `IndexMinPQ`, Rust `dary_heap` / `priority-queue`,
/// OCaml Jane Street `Core` (`change_priority`), and Go `Append`-into-dst
/// (`append_to`, `drain_into`, `drain_sorted_into`).
///
/// Keys must satisfy consistent `Eq` and `Hash` contracts (`a == b` implies
/// `a.hash() == b.hash()`).
///
/// # Example
/// ```mbt check
/// test {
///   let pq : @heap.IndexedHeap[String, Int32] = IndexedHeap([
///     ("a", 10),
///     ("b", 5),
///     ("c", 20),
///   ])
///   assert_eq(pq.peek(), Some(("b", 5)))
///   assert_true(pq.decrease_priority("c", 2))
///   assert_eq(pq.peek(), Some(("c", 2)))
///   assert_eq(pq.pop(), Some(("c", 2)))
///   assert_eq(pq.pop(), Some(("b", 5)))
///   assert_eq(pq.pop(), Some(("a", 10)))
/// }
/// ```
pub struct IndexedHeap[K, P] {
  priv mut keys : UninitializedArray[K]
  priv mut pris : UninitializedArray[P]
  priv mut hashes : FixedArray[Int32]
  priv mut buckets : FixedArray[Int32]
  priv mut bucket_pos : FixedArray[Int32]
  priv mut bucket_hashes : FixedArray[Int32]
  priv mut entry_cap : Int32
  priv mut bucket_cap : Int32
  priv mut mask : Int32
  priv mut len : Int32
  priv mut ver : Int32
}

///|
fn[K, P] IndexedHeap::empty_with_cap(capacity : Int32) -> IndexedHeap[K, P] {
  let h = IndexedHeap::{
    keys: UninitializedArray::make(0),
    pris: UninitializedArray::make(0),
    hashes: [],
    buckets: [],
    bucket_pos: FixedArray::make(1, EMPTY_BUCKET),
    bucket_hashes: FixedArray::make(1, 0),
    entry_cap: 0,
    bucket_cap: 0,
    mask: 0,
    len: 0,
    ver: 0,
  }
  if capacity > 0 {
    h.reserve(capacity)
  }
  h
}

///|
/// Creates an `IndexedHeap` populated from `entries` with optional preallocated
/// capacity for at least `capacity` entries. Duplicate keys update their
/// priority to the latest entry.
#alias(from_array)
pub fn[K : Eq + Hash, P : Compare] IndexedHeap::IndexedHeap(
  entries : ArrayView[(K, P)],
  capacity~ : Int32 = 0,
) -> IndexedHeap[K, P] {
  let req = if entries.length() > capacity {
    entries.length()
  } else {
    capacity
  }
  let h : IndexedHeap[K, P] = IndexedHeap::empty_with_cap(req)
  for i in 0..<entries.length() {
    let (k, p) = entries[i]
    ignore(h.set(k, p))
  }
  h
}

///|
/// Builds an `IndexedHeap` by consuming `(K, P)` pairs from `iter`.
pub fn[K : Eq + Hash, P : Compare] IndexedHeap::from_iter(
  iter : Iter[(K, P)],
) -> IndexedHeap[K, P] {
  let h : IndexedHeap[K, P] = IndexedHeap::empty_with_cap(0)
  for pair in iter {
    ignore(h.set(pair.0, pair.1))
  }
  h
}

///|
/// Returns the number of entries currently in the heap in `O(1)` time.
#inline
pub fn[K, P] IndexedHeap::length(self : IndexedHeap[K, P]) -> Int32 {
  self.len
}

///|
/// Returns `true` if `length() == 0`.
#inline
pub fn[K, P] IndexedHeap::is_empty(self : IndexedHeap[K, P]) -> Bool {
  self.len == 0
}

///|
/// Returns the current sparse bucket capacity (`0`, or a power of two `>= 16`).
#inline
pub fn[K, P] IndexedHeap::capacity(self : IndexedHeap[K, P]) -> Int32 {
  self.bucket_cap
}

///|
/// Cold linear-probe fallback after home bucket `home_b` collided.
fn[K : Eq, P] IndexedHeap::find_bucket_probe(
  self : IndexedHeap[K, P],
  key : K,
  h : Int32,
  home_b : Int32,
) -> Int32 {
  let mask = self.mask
  let bpos = self.bucket_pos
  let bhashes = self.bucket_hashes
  let keys = self.keys
  for b = (home_b + 1) & mask; ; b = (b + 1) & mask {
    let pos = bpos.unsafe_get(b)
    if pos == EMPTY_BUCKET {
      break EMPTY_BUCKET
    }
    if bhashes.unsafe_get(b) == h && keys.unsafe_get(pos) == key {
      break b
    }
  }
}

///|
/// Inserts `(pos, h)` into the first empty sparse bucket starting at `h & mask`
/// and returns that bucket index.
#inline
fn[K, P] IndexedHeap::index_insert(
  self : IndexedHeap[K, P],
  pos : Int32,
  h : Int32,
) -> Int32 {
  let mask = self.mask
  let bpos = self.bucket_pos
  let bhashes = self.bucket_hashes
  let mut b = h & mask
  while bpos.unsafe_get(b) != EMPTY_BUCKET {
    b = (b + 1) & mask
  }
  bpos.unsafe_set(b, pos)
  bhashes.unsafe_set(b, h)
  b
}

///|
/// Removes `bucket` from the sparse index via tombstone-free backward-shift
/// deletion, updating `buckets[shifted_pos] = hole` to keep the bijection exact.
fn[K, P] IndexedHeap::index_remove_bucket(
  self : IndexedHeap[K, P],
  bucket : Int32,
) -> Unit {
  let mask = self.mask
  let cap = mask + 1
  let bpos = self.bucket_pos
  let bhashes = self.bucket_hashes
  let buckets = self.buckets
  let mut hole = bucket
  let mut cur = (hole + 1) & mask
  while true {
    let pos = bpos.unsafe_get(cur)
    if pos == EMPTY_BUCKET {
      bpos.unsafe_set(hole, EMPTY_BUCKET)
      return
    }
    let ch = bhashes.unsafe_get(cur)
    let home = ch & mask
    let dist_cur = heap_probe_dist(cur, home, cap)
    let dist_hole = heap_probe_dist(hole, home, cap)
    if dist_hole < dist_cur {
      bpos.unsafe_set(hole, pos)
      bhashes.unsafe_set(hole, ch)
      buckets.unsafe_set(pos, hole)
      hole = cur
    }
    cur = (cur + 1) & mask
  }
}

///|
#inline(never)
fn[K, P] IndexedHeap::grow_dense(
  self : IndexedHeap[K, P],
  min_needed : Int32,
) -> Unit {
  let new_cap = heap_next_cap(self.entry_cap, min_needed)
  let new_keys : UninitializedArray[K] = UninitializedArray::make(new_cap)
  let new_pris : UninitializedArray[P] = UninitializedArray::make(new_cap)
  let new_hashes = FixedArray::make(new_cap, 0)
  let new_buckets = FixedArray::make(new_cap, 0)
  let old_keys = self.keys
  let old_pris = self.pris
  let old_hashes = self.hashes
  let old_buckets = self.buckets
  let len = self.len
  for i in 0..<len {
    new_keys.unsafe_set(i, old_keys.unsafe_get(i))
    new_pris.unsafe_set(i, old_pris.unsafe_get(i))
    new_hashes.unsafe_set(i, old_hashes.unsafe_get(i))
    new_buckets.unsafe_set(i, old_buckets.unsafe_get(i))
  }
  self.keys = new_keys
  self.pris = new_pris
  self.hashes = new_hashes
  self.buckets = new_buckets
  self.entry_cap = new_cap
}

///|
#inline(never)
fn[K, P] IndexedHeap::rehash_sparse(
  self : IndexedHeap[K, P],
  new_bucket_cap : Int32,
) -> Unit {
  self.bucket_pos = FixedArray::make(new_bucket_cap, EMPTY_BUCKET)
  self.bucket_hashes = FixedArray::make(new_bucket_cap, 0)
  self.bucket_cap = new_bucket_cap
  self.mask = new_bucket_cap - 1
  let hashes = self.hashes
  let buckets = self.buckets
  let len = self.len
  for pos in 0..<len {
    let b = self.index_insert(pos, hashes.unsafe_get(pos))
    buckets.unsafe_set(pos, b)
  }
  self.ver += 1
}

///|
/// Ensures room for at least `additional` new entries without reallocating.
pub fn[K, P] IndexedHeap::reserve(
  self : IndexedHeap[K, P],
  additional : Int32,
) -> Unit {
  guard additional > 0 else { return }
  let needed = heap_reserve_target(self.len, additional, INDEXED_MAX_CAP)
  if needed > self.entry_cap {
    self.grow_dense(needed)
  }
  let target_buckets = heap_index_cap(needed)
  if target_buckets > self.bucket_cap {
    self.rehash_sparse(target_buckets)
  }
}

///|
/// Compacts dense and sparse storage to the smallest valid size fitting
/// `length()`.
pub fn[K, P] IndexedHeap::shrink_to_fit(self : IndexedHeap[K, P]) -> Unit {
  let len = self.len
  if len == 0 {
    self.keys = UninitializedArray::make(0)
    self.pris = UninitializedArray::make(0)
    self.hashes = []
    self.buckets = []
    self.bucket_pos = FixedArray::make(1, EMPTY_BUCKET)
    self.bucket_hashes = FixedArray::make(1, 0)
    self.entry_cap = 0
    self.bucket_cap = 0
    self.mask = 0
    self.ver += 1
    return
  }
  if self.entry_cap > len {
    let new_keys : UninitializedArray[K] = UninitializedArray::make(len)
    let new_pris : UninitializedArray[P] = UninitializedArray::make(len)
    let new_hashes = FixedArray::make(len, 0)
    let new_buckets = FixedArray::make(len, 0)
    for i in 0..<len {
      new_keys.unsafe_set(i, self.keys.unsafe_get(i))
      new_pris.unsafe_set(i, self.pris.unsafe_get(i))
      new_hashes.unsafe_set(i, self.hashes.unsafe_get(i))
      new_buckets.unsafe_set(i, self.buckets.unsafe_get(i))
    }
    self.keys = new_keys
    self.pris = new_pris
    self.hashes = new_hashes
    self.buckets = new_buckets
    self.entry_cap = len
    self.ver += 1
  }
  let target_buckets = heap_index_cap(len)
  if target_buckets < self.bucket_cap {
    self.rehash_sparse(target_buckets)
  }
}

///|
/// Removes all entries in `O(bucket_cap)` time while retaining allocated
/// arrays and releasing stored key/priority references for GC.
pub fn[K, P] IndexedHeap::clear(self : IndexedHeap[K, P]) -> Unit {
  if self.len > 0 {
    self.bucket_pos.fill(EMPTY_BUCKET)
    self.keys = UninitializedArray::make(self.entry_cap)
    self.pris = UninitializedArray::make(self.entry_cap)
    self.len = 0
    self.ver += 1
  }
}

///|
/// Hole-based 4-ary sift-up maintaining the `buckets` <-> `bucket_pos`
/// bijection with zero hash lookups.
fn[K, P : Compare] IndexedHeap::sift_up(
  self : IndexedHeap[K, P],
  start_hole : Int32,
  key : K,
  pri : P,
  h : Int32,
  bucket : Int32,
) -> Unit {
  let keys = self.keys
  let pris = self.pris
  let hashes = self.hashes
  let buckets = self.buckets
  let bpos = self.bucket_pos
  let mut hole = start_hole
  while hole > 0 {
    let parent = (hole - 1) >> 2
    let pp = pris.unsafe_get(parent)
    if pri < pp {
      let pb = buckets.unsafe_get(parent)
      keys.unsafe_set(hole, keys.unsafe_get(parent))
      pris.unsafe_set(hole, pp)
      hashes.unsafe_set(hole, hashes.unsafe_get(parent))
      buckets.unsafe_set(hole, pb)
      bpos.unsafe_set(pb, hole)
      hole = parent
    } else {
      break
    }
  }
  keys.unsafe_set(hole, key)
  pris.unsafe_set(hole, pri)
  hashes.unsafe_set(hole, h)
  buckets.unsafe_set(hole, bucket)
  bpos.unsafe_set(bucket, hole)
  self.ver += 1
}

///|
/// Hole-based unrolled 4-way tournament sift-down maintaining the
/// `buckets` <-> `bucket_pos` bijection with zero hash lookups.
fn[K, P : Compare] IndexedHeap::sift_down(
  self : IndexedHeap[K, P],
  start_hole : Int32,
  key : K,
  pri : P,
  h : Int32,
  bucket : Int32,
) -> Unit {
  let keys = self.keys
  let pris = self.pris
  let hashes = self.hashes
  let buckets = self.buckets
  let bpos = self.bucket_pos
  let len = self.len
  let last_full = len - 4
  let mut hole = start_hole
  while true {
    let first = (hole << 2) + 1
    if first > last_full {
      if first < len {
        let end = dary4_child_end(first, len)
        let mut min_i = first
        let mut min_p = pris.unsafe_get(first)
        for j = first + 1; j < end; j = j + 1 {
          let pj = pris.unsafe_get(j)
          if pj < min_p {
            min_i = j
            min_p = pj
          }
        }
        if min_p < pri {
          let cb = buckets.unsafe_get(min_i)
          keys.unsafe_set(hole, keys.unsafe_get(min_i))
          pris.unsafe_set(hole, min_p)
          hashes.unsafe_set(hole, hashes.unsafe_get(min_i))
          buckets.unsafe_set(hole, cb)
          bpos.unsafe_set(cb, hole)
          hole = min_i
        }
      }
      break
    }
    let p0 = pris.unsafe_get(first)
    let p1 = pris.unsafe_get(first + 1)
    let p2 = pris.unsafe_get(first + 2)
    let p3 = pris.unsafe_get(first + 3)
    let mut min_i = first
    let mut min_p = p0
    if p1 < min_p {
      min_i = first + 1
      min_p = p1
    }
    let mut r_i = first + 2
    let mut r_p = p2
    if p3 < r_p {
      r_i = first + 3
      r_p = p3
    }
    if r_p < min_p {
      min_i = r_i
      min_p = r_p
    }
    if min_p < pri {
      let cb = buckets.unsafe_get(min_i)
      keys.unsafe_set(hole, keys.unsafe_get(min_i))
      pris.unsafe_set(hole, min_p)
      hashes.unsafe_set(hole, hashes.unsafe_get(min_i))
      buckets.unsafe_set(hole, cb)
      bpos.unsafe_set(cb, hole)
      hole = min_i
    } else {
      break
    }
  }
  keys.unsafe_set(hole, key)
  pris.unsafe_set(hole, pri)
  hashes.unsafe_set(hole, h)
  buckets.unsafe_set(hole, bucket)
  bpos.unsafe_set(bucket, hole)
  self.ver += 1
}

///|
/// Inserts a key known to be absent (with precomputed hash `h`).
fn[K, P : Compare] IndexedHeap::insert_absent(
  self : IndexedHeap[K, P],
  key : K,
  pri : P,
  h : Int32,
) -> Unit {
  let pos = self.len
  if pos == self.entry_cap {
    self.grow_dense(pos + 1)
  }
  if (pos + 1) * 2 > self.bucket_cap {
    self.rehash_sparse(heap_index_cap(pos + 1))
  }
  let b = self.index_insert(pos, h)
  self.len = pos + 1
  self.sift_up(pos, key, pri, h, b)
}

///|
/// Internal removal given an already-located sparse `bucket` and heap `pos`.
fn[K, P : Compare] IndexedHeap::remove_at(
  self : IndexedHeap[K, P],
  bucket : Int32,
  pos : Int32,
) -> Unit {
  // Remove from sparse index first so any backward shift affecting `last`
  // updates `self.buckets[last]` before we read it below.
  self.index_remove_bucket(bucket)
  let last = self.len - 1
  self.len = last
  self.ver += 1
  if pos < last {
    let lk = self.keys.unsafe_get(last)
    let lp = self.pris.unsafe_get(last)
    let lh = self.hashes.unsafe_get(last)
    let lb = self.buckets.unsafe_get(last)
    if pos > 0 && lp < self.pris.unsafe_get(dary4_parent(pos)) {
      self.sift_up(pos, lk, lp, lh, lb)
    } else {
      self.sift_down(pos, lk, lp, lh, lb)
    }
  }
}

///|
/// Returns `true` if `key` is present in `O(1)` time.
pub fn[K : Eq + Hash, P] IndexedHeap::contains(
  self : IndexedHeap[K, P],
  key : K,
) -> Bool {
  let h = Hash::hash(key)
  let b0 = h & self.mask
  let pos0 = self.bucket_pos.unsafe_get(b0)
  guard pos0 != EMPTY_BUCKET else { false }
  if self.bucket_hashes.unsafe_get(b0) == h && self.keys.unsafe_get(pos0) == key {
    true
  } else {
    self.find_bucket_probe(key, h, b0) != EMPTY_BUCKET
  }
}

///|
/// Returns the current priority associated with `key` in `O(1)` time, or `None`
/// if absent.
pub fn[K : Eq + Hash, P] IndexedHeap::get_priority(
  self : IndexedHeap[K, P],
  key : K,
) -> P? {
  let h = Hash::hash(key)
  let b0 = h & self.mask
  let pos0 = self.bucket_pos.unsafe_get(b0)
  guard pos0 != EMPTY_BUCKET else { None }
  if self.bucket_hashes.unsafe_get(b0) == h && self.keys.unsafe_get(pos0) == key {
    return Some(self.pris.unsafe_get(pos0))
  }
  let b = self.find_bucket_probe(key, h, b0)
  guard b != EMPTY_BUCKET else { None }
  Some(self.pris.unsafe_get(self.bucket_pos.unsafe_get(b)))
}

///|
/// Returns the minimum-priority `(K, P)` entry in `O(1)` time without removing
/// it, or `None` if empty.
#inline
pub fn[K, P] IndexedHeap::peek(self : IndexedHeap[K, P]) -> (K, P)? {
  guard self.len > 0 else { None }
  Some((self.keys.unsafe_get(0), self.pris.unsafe_get(0)))
}

///|
/// Inserts `(key, priority)` or updates `key`'s priority in `O(log4 n)` time,
/// returning the previous priority if `key` was already present.
#owned(key, priority)
pub fn[K : Eq + Hash, P : Compare] IndexedHeap::set(
  self : IndexedHeap[K, P],
  key : K,
  priority : P,
) -> P? {
  let h = Hash::hash(key)
  let b0 = h & self.mask
  let pos0 = self.bucket_pos.unsafe_get(b0)
  if pos0 == EMPTY_BUCKET {
    let pos = self.len
    if pos < self.entry_cap && (pos + 1) * 2 <= self.bucket_cap {
      self.bucket_pos.unsafe_set(b0, pos)
      self.bucket_hashes.unsafe_set(b0, h)
      self.len = pos + 1
      self.sift_up(pos, key, priority, h, b0)
      return None
    }
    self.insert_absent(key, priority, h)
    return None
  }
  let b = if self.bucket_hashes.unsafe_get(b0) == h &&
    self.keys.unsafe_get(pos0) == key {
    b0
  } else {
    self.find_bucket_probe(key, h, b0)
  }
  if b != EMPTY_BUCKET {
    let pos = self.bucket_pos.unsafe_get(b)
    let old_p = self.pris.unsafe_get(pos)
    if priority < old_p {
      self.sift_up(pos, self.keys.unsafe_get(pos), priority, h, b)
    } else if priority > old_p {
      self.sift_down(pos, self.keys.unsafe_get(pos), priority, h, b)
    } else {
      self.pris.unsafe_set(pos, priority)
    }
    return Some(old_p)
  }
  self.insert_absent(key, priority, h)
  None
}

///|
/// Decreases `key`'s priority to `new_priority` in `O(log4 n)` time if `key`
/// is present and `new_priority < current_priority` (Dijkstra relaxation hot
/// path). Returns `true` if updated.
pub fn[K : Eq + Hash, P : Compare] IndexedHeap::decrease_priority(
  self : IndexedHeap[K, P],
  key : K,
  new_priority : P,
) -> Bool {
  let h = Hash::hash(key)
  let b0 = h & self.mask
  let pos0 = self.bucket_pos.unsafe_get(b0)
  guard pos0 != EMPTY_BUCKET else { false }
  let b = if self.bucket_hashes.unsafe_get(b0) == h &&
    self.keys.unsafe_get(pos0) == key {
    b0
  } else {
    let found = self.find_bucket_probe(key, h, b0)
    guard found != EMPTY_BUCKET else { return false }
    found
  }
  let pos = self.bucket_pos.unsafe_get(b)
  if new_priority < self.pris.unsafe_get(pos) {
    self.sift_up(pos, self.keys.unsafe_get(pos), new_priority, h, b)
    true
  } else {
    false
  }
}

///|
/// Increases `key`'s priority to `new_priority` in `O(log4 n)` time if `key`
/// is present and `new_priority > current_priority`. Returns `true` if updated.
pub fn[K : Eq + Hash, P : Compare] IndexedHeap::increase_priority(
  self : IndexedHeap[K, P],
  key : K,
  new_priority : P,
) -> Bool {
  let h = Hash::hash(key)
  let b0 = h & self.mask
  let pos0 = self.bucket_pos.unsafe_get(b0)
  guard pos0 != EMPTY_BUCKET else { false }
  let b = if self.bucket_hashes.unsafe_get(b0) == h &&
    self.keys.unsafe_get(pos0) == key {
    b0
  } else {
    let found = self.find_bucket_probe(key, h, b0)
    guard found != EMPTY_BUCKET else { return false }
    found
  }
  let pos = self.bucket_pos.unsafe_get(b)
  if new_priority > self.pris.unsafe_get(pos) {
    self.sift_down(pos, self.keys.unsafe_get(pos), new_priority, h, b)
    true
  } else {
    false
  }
}

///|
/// Single-lookup four-state atomic priority transition modeled after OCaml
/// Jane Street `Core`:
/// - `None -> None`: no-op;
/// - `None -> Some(p)`: inserts `(key, p)`;
/// - `Some(p) -> Some(p2)`: updates priority and re-heaps in place;
/// - `Some(p) -> None`: removes `key`.
#locals(f)
pub fn[K : Eq + Hash, P : Compare] IndexedHeap::change_priority(
  self : IndexedHeap[K, P],
  key : K,
  f : (P?) -> P? raise?,
) -> Unit raise? {
  let h = Hash::hash(key)
  let b0 = h & self.mask
  let pos0 = self.bucket_pos.unsafe_get(b0)
  let b = if pos0 == EMPTY_BUCKET {
    EMPTY_BUCKET
  } else if self.bucket_hashes.unsafe_get(b0) == h &&
    self.keys.unsafe_get(pos0) == key {
    b0
  } else {
    self.find_bucket_probe(key, h, b0)
  }
  let v0 = self.ver
  if b != EMPTY_BUCKET {
    let pos = self.bucket_pos.unsafe_get(b)
    let old_p = self.pris.unsafe_get(pos)
    match f(Some(old_p)) {
      Some(new_p) =>
        if self.ver == v0 {
          if new_p < old_p {
            self.sift_up(pos, self.keys.unsafe_get(pos), new_p, h, b)
          } else if new_p > old_p {
            self.sift_down(pos, self.keys.unsafe_get(pos), new_p, h, b)
          } else {
            self.pris.unsafe_set(pos, new_p)
          }
        } else {
          ignore(self.set(key, new_p))
        }
      None =>
        if self.ver == v0 {
          self.remove_at(b, pos)
        } else {
          ignore(self.remove(key))
        }
    }
  } else if f(None) is Some(new_p) {
    if self.ver == v0 {
      self.insert_absent(key, new_p, h)
    } else {
      ignore(self.set(key, new_p))
    }
  }
}

///|
/// Removes and returns the minimum-priority `(K, P)` entry in `O(log4 n)` time
/// (with zero hash probing to locate the root's bucket), or `None` if empty.
pub fn[K, P : Compare] IndexedHeap::pop(self : IndexedHeap[K, P]) -> (K, P)? {
  let len = self.len
  guard len > 0 else { None }
  let k0 = self.keys.unsafe_get(0)
  let p0 = self.pris.unsafe_get(0)
  let b0 = self.buckets.unsafe_get(0)
  self.index_remove_bucket(b0)
  let new_len = len - 1
  self.len = new_len
  self.ver += 1
  if new_len > 0 {
    let lk = self.keys.unsafe_get(new_len)
    let lp = self.pris.unsafe_get(new_len)
    let lh = self.hashes.unsafe_get(new_len)
    let lb = self.buckets.unsafe_get(new_len)
    self.sift_down(0, lk, lp, lh, lb)
  }
  Some((k0, p0))
}

///|
/// Removes `key` in `O(log4 n)` time and returns its priority, or `None` if
/// absent.
pub fn[K : Eq + Hash, P : Compare] IndexedHeap::remove(
  self : IndexedHeap[K, P],
  key : K,
) -> P? {
  let h = Hash::hash(key)
  let b0 = h & self.mask
  let pos0 = self.bucket_pos.unsafe_get(b0)
  guard pos0 != EMPTY_BUCKET else { None }
  let b = if self.bucket_hashes.unsafe_get(b0) == h &&
    self.keys.unsafe_get(pos0) == key {
    b0
  } else {
    let found = self.find_bucket_probe(key, h, b0)
    guard found != EMPTY_BUCKET else { return None }
    found
  }
  let pos = self.bucket_pos.unsafe_get(b)
  let old_p = self.pris.unsafe_get(pos)
  self.remove_at(b, pos)
  Some(old_p)
}

///|
/// Visits each `(K, P)` entry in internal heap-array order without closure
/// allocation.
#locals(f)
pub fn[K, P] IndexedHeap::each(
  self : IndexedHeap[K, P],
  f : (K, P) -> Unit raise?,
) -> Unit raise? {
  let keys = self.keys
  let pris = self.pris
  let len = self.len
  for i in 0..<len {
    f(keys.unsafe_get(i), pris.unsafe_get(i))
  }
}

///|
/// Returns a lazy iterator yielding `(K, P)` pairs in internal heap-array
/// order.
pub fn[K, P] IndexedHeap::iter(self : IndexedHeap[K, P]) -> Iter[(K, P)] {
  let mut i = 0
  let len = self.len
  let keys = self.keys
  let pris = self.pris
  Iter(
    fn() {
      guard i < len else { None }
      let res = (keys.unsafe_get(i), pris.unsafe_get(i))
      i += 1
      Some(res)
    },
    size_hint=len,
  )
}

///|
/// Returns a lazy key-priority iterator in internal heap-array order.
pub fn[K, P] IndexedHeap::iter2(self : IndexedHeap[K, P]) -> Iter2[K, P] {
  Iter2(self.iter())
}

///|
/// Returns a lazy iterator yielding keys in internal heap-array order.
pub fn[K, P] IndexedHeap::keys(self : IndexedHeap[K, P]) -> Iter[K] {
  let mut i = 0
  let len = self.len
  let keys = self.keys
  Iter(
    fn() {
      guard i < len else { None }
      let k = keys.unsafe_get(i)
      i += 1
      Some(k)
    },
    size_hint=len,
  )
}

///|
/// Returns a lazy iterator yielding priorities in internal heap-array order.
pub fn[K, P] IndexedHeap::priorities(self : IndexedHeap[K, P]) -> Iter[P] {
  let mut i = 0
  let len = self.len
  let pris = self.pris
  Iter(
    fn() {
      guard i < len else { None }
      let p = pris.unsafe_get(i)
      i += 1
      Some(p)
    },
    size_hint=len,
  )
}

///|
fn[K, P] indexed_heap_append_to(
  src : IndexedHeap[K, P],
  dst : Array[(K, P)],
) -> Unit {
  let len = src.len
  guard len > 0 else { return }
  dst.reserve_capacity(dst.length() + len)
  let keys = src.keys
  let pris = src.pris
  for i in 0..<len {
    dst.push((keys.unsafe_get(i), pris.unsafe_get(i)))
  }
}

///|
/// Appends entries in internal heap-array order into `dst` (Go-style
/// caller-buffer reuse).
pub fn[K, P] IndexedHeap::append_to(
  self : IndexedHeap[K, P],
  dst : Array[(K, P)],
) -> Unit {
  indexed_heap_append_to(self, dst)
}

///|
/// Moves entries in internal heap-array order into `dst` and clears the heap
/// while retaining allocated capacity.
pub fn[K, P] IndexedHeap::drain_into(
  self : IndexedHeap[K, P],
  dst : Array[(K, P)],
) -> Unit {
  indexed_heap_append_to(self, dst)
  self.clear()
}

///|
/// Sifts `(key, pri)` down within `keys[0..<len]` / `pris[0..<len]` without
/// touching the sparse hash index (used exclusively by `drain_sorted_into`,
/// which clears the entire index once at the end).
fn[K, P : Compare] sift_down_dense_pairs(
  keys : UninitializedArray[K],
  pris : UninitializedArray[P],
  len : Int32,
  key : K,
  pri : P,
) -> Unit {
  if len < 2 {
    keys.unsafe_set(0, key)
    pris.unsafe_set(0, pri)
    return
  }
  let last_parent = heap_last_parent(len)
  let last_full = len - 4
  let mut hole = 0
  while hole <= last_parent {
    let first = dary4_first_child(hole)
    if first > last_full {
      let mut min_i = first
      let mut min_p = pris.unsafe_get(first)
      for j = first + 1; j < len; j = j + 1 {
        let pj = pris.unsafe_get(j)
        if pj < min_p {
          min_i = j
          min_p = pj
        }
      }
      if min_p < pri {
        keys.unsafe_set(hole, keys.unsafe_get(min_i))
        pris.unsafe_set(hole, min_p)
        hole = min_i
      }
      break
    }
    let p0 = pris.unsafe_get(first)
    let p1 = pris.unsafe_get(first + 1)
    let p2 = pris.unsafe_get(first + 2)
    let p3 = pris.unsafe_get(first + 3)
    let mut min_i = first
    let mut min_p = p0
    if p1 < min_p {
      min_i = first + 1
      min_p = p1
    }
    let mut r_i = first + 2
    let mut r_p = p2
    if p3 < r_p {
      r_i = first + 3
      r_p = p3
    }
    if r_p < min_p {
      min_i = r_i
      min_p = r_p
    }
    if min_p < pri {
      keys.unsafe_set(hole, keys.unsafe_get(min_i))
      pris.unsafe_set(hole, min_p)
      hole = min_i
    } else {
      break
    }
  }
  keys.unsafe_set(hole, key)
  pris.unsafe_set(hole, pri)
}

///|
/// Pops entries in ascending priority order into `dst` (`O(n log4 n)`) and
/// empties the heap while retaining allocated capacity.
pub fn[K, P : Compare] IndexedHeap::drain_sorted_into(
  self : IndexedHeap[K, P],
  dst : Array[(K, P)],
) -> Unit {
  let mut rem = self.len
  guard rem > 0 else { return }
  dst.reserve_capacity(dst.length() + rem)
  let keys = self.keys
  let pris = self.pris
  while rem > 0 {
    let k0 = keys.unsafe_get(0)
    let p0 = pris.unsafe_get(0)
    rem -= 1
    if rem > 0 {
      sift_down_dense_pairs(
        keys,
        pris,
        rem,
        keys.unsafe_get(rem),
        pris.unsafe_get(rem),
      )
    }
    dst.push((k0, p0))
  }
  self.clear()
}

///|
/// Returns entries in internal heap-array order as a fresh `Array[(K, P)]`.
pub fn[K, P] IndexedHeap::to_array(self : IndexedHeap[K, P]) -> Array[(K, P)] {
  let out : Array[(K, P)] = Array(capacity=self.len)
  self.append_to(out)
  out
}

///|
pub impl[K, P] Default for IndexedHeap[K, P] with fn default() {
  IndexedHeap::empty_with_cap(0)
}

///|
/// Order-independent key-priority equality reusing cached hashes without
/// re-hashing `K`.
pub impl[K : Eq, P : Eq] Eq for IndexedHeap[K, P] with fn equal(self, other) {
  guard self.len == other.len else { false }
  let keys = self.keys
  let pris = self.pris
  let hashes = self.hashes
  let len = self.len
  for i in 0..<len {
    let k = keys.unsafe_get(i)
    let h = hashes.unsafe_get(i)
    let b0 = h & other.mask
    let pos0 = other.bucket_pos.unsafe_get(b0)
    guard pos0 != EMPTY_BUCKET else { return false }
    let ob = if other.bucket_hashes.unsafe_get(b0) == h &&
      other.keys.unsafe_get(pos0) == k {
      b0
    } else {
      let found = other.find_bucket_probe(k, h, b0)
      guard found != EMPTY_BUCKET else { return false }
      found
    }
    let opos = other.bucket_pos.unsafe_get(ob)
    guard pris.unsafe_get(i) == other.pris.unsafe_get(opos) else {
      return false
    }
  }
  true
}

///|
pub impl[K : @debug.Debug, P : @debug.Debug] @debug.Debug for IndexedHeap[K, P] with fn to_repr(
  self,
) {
  @debug.Repr::opaque_("IndexedHeap", Repr(self.to_array()))
}
