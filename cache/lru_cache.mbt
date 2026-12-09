// SAFETY NOTE
// `keys` and `vals` are `UninitializedArray` pools of length `max_cap`, paired
// with flat `FixedArray` SoA arrays `hashes`, `prev`, and `next` of length
// `max_cap`. Every live entry has a unique slot index `s in 0..<bump <= max_cap`
// linked in the intrusive doubly-linked MRU..LRU list (`mru_head`..`lru_tail`,
// sentinel `-1`) and indexed by the fixed power-of-two open-addressing table
// `(bucket_slots, bucket_hashes)` of length `index_cap >= 2 * max_cap`
// (formally proved by `cache_index_cap`, guaranteeing load factor <= 50%).
// Deletions use tombstone-free backward-shift probing (using the formally
// proved `cache_probe_dist`), so lookup and eviction loops always terminate
// without ever triggering a full-table rehash or heap allocation after
// construction. Stats counters are stored as split 30-bit/high-bit `Int32`
// pairs so hot paths incur zero `BigInt` allocations on `js`.

///|
/// A fixed-capacity Least-Recently-Used (LRU) cache backed by flat SoA arrays
/// with zero per-entry node allocations after construction.
///
/// Combines a fixed `<= 50%`-load open-addressing hash index with tombstone-free
/// backward-shift deletion (eliminating rehash latency spikes under steady-state
/// eviction), an intrusive flat-array MRU/LRU doubly-linked list (`prev` /
/// `next` `Int32` indices), zero-`BigInt` split-`Int32` stats counters,
/// OCaml Jane Street `Core` single-lookup `change`, and Go-style
/// caller-buffer reuse (`append_to` / `drain_into`).
///
/// Keys must satisfy consistent `Eq` and `Hash` contracts (`a == b` implies
/// `a.hash() == b.hash()`).
///
/// # Example
/// ```mbt check
/// test {
///   let lru : @cache.LruCache[String, Int32] = LruCache(2)
///   ignore(lru.set("a", 1))
///   ignore(lru.set("b", 2))
///   assert_eq(lru.get("a"), Some(1))
///   assert_eq(lru.set_evicting("c", 3), Some(("b", 2)))
///   assert_eq(lru.peek("b"), None)
///   assert_eq(lru.to_array(), [("c", 3), ("a", 1)])
/// }
/// ```
pub struct LruCache[K, V] {
  priv mut keys : UninitializedArray[K]
  priv mut vals : UninitializedArray[V]
  priv hashes : FixedArray[Int32]
  priv prev : FixedArray[Int32]
  priv next : FixedArray[Int32]
  priv bucket_slots : FixedArray[Int32]
  priv bucket_hashes : FixedArray[Int32]
  priv max_cap : Int32
  priv index_mask : Int32
  priv mut mru_head : Int32
  priv mut lru_tail : Int32
  priv mut free_head : Int32
  priv mut bump : Int32
  priv mut len : Int32
  priv mut ver : Int32
  priv mut hit_lo : Int32
  priv mut hit_hi : Int32
  priv mut miss_lo : Int32
  priv mut miss_hi : Int32
  priv mut evict_lo : Int32
  priv mut evict_hi : Int32
}

///|
/// Creates an empty `LruCache` with fixed maximum entry capacity `capacity`
/// (negative values are clamped to `0`; values above `2^27` are clamped to
/// `2^27`).
pub fn[K, V] LruCache::LruCache(capacity : Int32) -> LruCache[K, V] {
  let max_cap = clamp_cache_cap(capacity)
  let index_cap = cache_index_cap(max_cap)
  // Keep a 1-slot empty sentinel table when `max_cap == 0` so `contains`,
  // `peek`, `get`, and `remove` skip a redundant `len > 0` check on every
  // lookup.
  let table_len = if index_cap == 0 { 1 } else { index_cap }
  let index_mask = table_len - 1
  {
    keys: UninitializedArray::make(max_cap),
    vals: UninitializedArray::make(max_cap),
    hashes: FixedArray::make(max_cap, 0),
    prev: FixedArray::make(max_cap, EMPTY_SLOT),
    next: FixedArray::make(max_cap, EMPTY_SLOT),
    bucket_slots: FixedArray::make(table_len, EMPTY_SLOT),
    bucket_hashes: FixedArray::make(table_len, 0),
    max_cap,
    index_mask,
    mru_head: EMPTY_SLOT,
    lru_tail: EMPTY_SLOT,
    free_head: EMPTY_SLOT,
    bump: 0,
    len: 0,
    ver: 0,
    hit_lo: 0,
    hit_hi: 0,
    miss_lo: 0,
    miss_hi: 0,
    evict_lo: 0,
    evict_hi: 0,
  }
}

///|
/// Returns the current number of cached entries in `O(1)` time.
#inline
pub fn[K, V] LruCache::length(self : LruCache[K, V]) -> Int32 {
  self.len
}

///|
/// Returns the fixed maximum entry capacity in `O(1)` time.
#inline
pub fn[K, V] LruCache::capacity(self : LruCache[K, V]) -> Int32 {
  self.max_cap
}

///|
/// Returns `true` if `length() == 0`.
#inline
pub fn[K, V] LruCache::is_empty(self : LruCache[K, V]) -> Bool {
  self.len == 0
}

///|
/// Returns `true` if `length() == capacity()`.
#inline
pub fn[K, V] LruCache::is_full(self : LruCache[K, V]) -> Bool {
  self.len == self.max_cap
}

///|
/// Returns a snapshot of recorded `hits`, `misses`, and `evictions`.
pub fn[K, V] LruCache::stats(self : LruCache[K, V]) -> CacheStats {
  {
    hits: combine_stat(self.hit_lo, self.hit_hi),
    misses: combine_stat(self.miss_lo, self.miss_hi),
    evictions: combine_stat(self.evict_lo, self.evict_hi),
  }
}

///|
/// Resets recorded hit, miss, and eviction counters to `0`.
pub fn[K, V] LruCache::reset_stats(self : LruCache[K, V]) -> Unit {
  self.hit_lo = 0
  self.hit_hi = 0
  self.miss_lo = 0
  self.miss_hi = 0
  self.evict_lo = 0
  self.evict_hi = 0
}

///|
#inline
fn[K, V] LruCache::bump_hit(self : LruCache[K, V]) -> Unit {
  let n = self.hit_lo + 1
  if n < STAT_CARRY {
    self.hit_lo = n
  } else {
    self.hit_lo = 0
    self.hit_hi += 1
  }
}

///|
#inline
fn[K, V] LruCache::bump_miss(self : LruCache[K, V]) -> Unit {
  let n = self.miss_lo + 1
  if n < STAT_CARRY {
    self.miss_lo = n
  } else {
    self.miss_lo = 0
    self.miss_hi += 1
  }
}

///|
#inline
fn[K, V] LruCache::bump_evict(self : LruCache[K, V]) -> Unit {
  let n = self.evict_lo + 1
  if n < STAT_CARRY {
    self.evict_lo = n
  } else {
    self.evict_lo = 0
    self.evict_hi += 1
  }
}

///|
/// Cold linear-probe fallback after home bucket `home_b` collided with another
/// key. Returns the matching slot index, or `-1` if absent.
#inline(never)
fn[K : Eq, V] LruCache::find_slot_probe(
  self : LruCache[K, V],
  key : K,
  h : Int32,
  home_b : Int32,
) -> Int32 {
  let mask = self.index_mask
  let bslots = self.bucket_slots
  let bhashes = self.bucket_hashes
  let keys = self.keys
  for b = (home_b + 1) & mask; ; b = (b + 1) & mask {
    let s = bslots.unsafe_get(b)
    if s == EMPTY_SLOT {
      break EMPTY_SLOT
    }
    if bhashes.unsafe_get(b) == h && keys.unsafe_get(s) == key {
      break s
    }
  }
}

///|
/// Returns the bucket index holding `key`, or `-1` if absent.
fn[K : Eq, V] LruCache::find_bucket(
  self : LruCache[K, V],
  key : K,
  h : Int32,
) -> Int32 {
  let mask = self.index_mask
  let bslots = self.bucket_slots
  let bhashes = self.bucket_hashes
  let keys = self.keys
  for b = h & mask; ; b = (b + 1) & mask {
    let s = bslots.unsafe_get(b)
    if s == EMPTY_SLOT {
      break EMPTY_SLOT
    }
    if bhashes.unsafe_get(b) == h && keys.unsafe_get(s) == key {
      break b
    }
  }
}

///|
/// Inserts `(h, slot)` into the first empty bucket starting at `h & mask`.
#inline
fn[K, V] LruCache::index_insert(
  self : LruCache[K, V],
  h : Int32,
  slot : Int32,
) -> Unit {
  let mask = self.index_mask
  let bslots = self.bucket_slots
  let bhashes = self.bucket_hashes
  let mut b = h & mask
  while bslots.unsafe_get(b) != EMPTY_SLOT {
    b = (b + 1) & mask
  }
  bslots.unsafe_set(b, slot)
  bhashes.unsafe_set(b, h)
}

///|
/// Removes the entry at bucket `bucket` using tombstone-free backward-shift
/// deletion so probe chains remain compact without rehash pauses.
fn[K, V] LruCache::index_remove_bucket(
  self : LruCache[K, V],
  bucket : Int32,
) -> Unit {
  let mask = self.index_mask
  let cap = mask + 1
  let bslots = self.bucket_slots
  let bhashes = self.bucket_hashes
  let mut hole = bucket
  let mut cur = (hole + 1) & mask
  while true {
    let s = bslots.unsafe_get(cur)
    if s == EMPTY_SLOT {
      bslots.unsafe_set(hole, EMPTY_SLOT)
      return
    }
    let ch = bhashes.unsafe_get(cur)
    let home = ch & mask
    let dist_cur = cache_probe_dist(cur, home, cap)
    let dist_hole = cache_probe_dist(hole, home, cap)
    if dist_hole < dist_cur {
      bslots.unsafe_set(hole, s)
      bhashes.unsafe_set(hole, ch)
      hole = cur
    }
    cur = (cur + 1) & mask
  }
}

///|
/// Finds the bucket pointing to a known live `slot` by its cached hash `h`.
#inline
fn[K, V] LruCache::find_bucket_by_slot(
  self : LruCache[K, V],
  slot : Int32,
  h : Int32,
) -> Int32 {
  let mask = self.index_mask
  let bslots = self.bucket_slots
  let mut b = h & mask
  while bslots.unsafe_get(b) != slot {
    b = (b + 1) & mask
  }
  b
}

///|
/// Unlinks a live slot `s` from the intrusive MRU..LRU doubly-linked list.
#inline
fn[K, V] LruCache::unlink_slot(self : LruCache[K, V], s : Int32) -> Unit {
  let prev_arr = self.prev
  let next_arr = self.next
  let p = prev_arr.unsafe_get(s)
  let n = next_arr.unsafe_get(s)
  if p == EMPTY_SLOT {
    self.mru_head = n
  } else {
    next_arr.unsafe_set(p, n)
  }
  if n == EMPTY_SLOT {
    self.lru_tail = p
  } else {
    prev_arr.unsafe_set(n, p)
  }
}

///|
/// Attaches slot `s` at the MRU head of the doubly-linked list.
#inline
fn[K, V] LruCache::attach_front(self : LruCache[K, V], s : Int32) -> Unit {
  let old_head = self.mru_head
  self.prev.unsafe_set(s, EMPTY_SLOT)
  self.next.unsafe_set(s, old_head)
  if old_head == EMPTY_SLOT {
    self.lru_tail = s
  } else {
    self.prev.unsafe_set(old_head, s)
  }
  self.mru_head = s
}

///|
/// Promotes an existing live non-MRU slot `s` (`s != mru_head`) to MRU head.
#inline(never)
fn[K, V] LruCache::promote_non_head(self : LruCache[K, V], s : Int32) -> Unit {
  let prev_arr = self.prev
  let next_arr = self.next
  let p = prev_arr.unsafe_get(s)
  let n = next_arr.unsafe_get(s)
  next_arr.unsafe_set(p, n)
  if n == EMPTY_SLOT {
    self.lru_tail = p
  } else {
    prev_arr.unsafe_set(n, p)
  }
  let old_head = self.mru_head
  prev_arr.unsafe_set(s, EMPTY_SLOT)
  next_arr.unsafe_set(s, old_head)
  prev_arr.unsafe_set(old_head, s)
  self.mru_head = s
}

///|
/// Promotes the reused `lru_tail` slot `s` directly to `mru_head` (no-op when
/// `max_cap == 1`).
#inline
fn[K, V] LruCache::promote_tail_to_front(
  self : LruCache[K, V],
  s : Int32,
) -> Unit {
  let old_head = self.mru_head
  if s == old_head {
    return
  }
  let prev_arr = self.prev
  let next_arr = self.next
  let p = prev_arr.unsafe_get(s)
  next_arr.unsafe_set(p, EMPTY_SLOT)
  self.lru_tail = p
  prev_arr.unsafe_set(s, EMPTY_SLOT)
  next_arr.unsafe_set(s, old_head)
  prev_arr.unsafe_set(old_head, s)
  self.mru_head = s
}

///|
/// Allocates a free slot index (`0 <= s < max_cap`) from the free list or bump
/// watermark. Caller must ensure `self.len < self.max_cap`.
#inline
fn[K, V] LruCache::alloc_slot(self : LruCache[K, V]) -> Int32 {
  let fh = self.free_head
  if fh != EMPTY_SLOT {
    self.free_head = self.next.unsafe_get(fh)
    fh
  } else {
    let s = self.bump
    self.bump = s + 1
    s
  }
}

///|
/// Inserts a key known to be absent (with precomputed hash `h`), evicting the
/// LRU tail slot in place if full. Caller must ensure `self.max_cap > 0`.
#inline
fn[K, V] LruCache::insert_absent(
  self : LruCache[K, V],
  key : K,
  value : V,
  h : Int32,
) -> Unit {
  if self.len < self.max_cap {
    let s = self.alloc_slot()
    self.keys.unsafe_set(s, key)
    self.vals.unsafe_set(s, value)
    self.hashes.unsafe_set(s, h)
    self.index_insert(h, s)
    self.attach_front(s)
    self.len += 1
    self.ver += 1
  } else {
    // Reuse the LRU tail slot in place (zero allocation).
    let s = self.lru_tail
    let old_h = self.hashes.unsafe_get(s)
    let old_b = self.find_bucket_by_slot(s, old_h)
    self.index_remove_bucket(old_b)
    self.keys.unsafe_set(s, key)
    self.vals.unsafe_set(s, value)
    self.hashes.unsafe_set(s, h)
    self.index_insert(h, s)
    self.promote_tail_to_front(s)
    self.bump_evict()
    self.ver += 1
  }
}

///|
/// Returns `true` if `key` is present without changing recency order or stats.
pub fn[K : Eq + Hash, V] LruCache::contains(
  self : LruCache[K, V],
  key : K,
) -> Bool {
  let h = Hash::hash(key)
  let b = h & self.index_mask
  let s0 = self.bucket_slots.unsafe_get(b)
  guard s0 != EMPTY_SLOT else { false }
  if self.bucket_hashes.unsafe_get(b) == h && self.keys.unsafe_get(s0) == key {
    true
  } else {
    self.find_slot_probe(key, h, b) != EMPTY_SLOT
  }
}

///|
/// Looks up `key` in `O(1)` time without changing recency order or updating
/// `stats()`.
pub fn[K : Eq + Hash, V] LruCache::peek(self : LruCache[K, V], key : K) -> V? {
  let h = Hash::hash(key)
  let b = h & self.index_mask
  let s0 = self.bucket_slots.unsafe_get(b)
  guard s0 != EMPTY_SLOT else { None }
  if self.bucket_hashes.unsafe_get(b) == h && self.keys.unsafe_get(s0) == key {
    return Some(self.vals.unsafe_get(s0))
  }
  let s = self.find_slot_probe(key, h, b)
  guard s != EMPTY_SLOT else { None }
  Some(self.vals.unsafe_get(s))
}

///|
/// Looks up `key` in `O(1)` time, promoting it to MRU and recording a hit or
/// miss in `stats()`.
pub fn[K : Eq + Hash, V] LruCache::get(self : LruCache[K, V], key : K) -> V? {
  let h = Hash::hash(key)
  let b = h & self.index_mask
  let s0 = self.bucket_slots.unsafe_get(b)
  guard s0 != EMPTY_SLOT else {
    self.bump_miss()
    None
  }
  let s = if self.bucket_hashes.unsafe_get(b) == h &&
    self.keys.unsafe_get(s0) == key {
    s0
  } else {
    let found = self.find_slot_probe(key, h, b)
    guard found != EMPTY_SLOT else {
      self.bump_miss()
      return None
    }
    found
  }
  self.bump_hit()
  if s != self.mru_head {
    self.promote_non_head(s)
  }
  Some(self.vals.unsafe_get(s))
}

///|
/// Inserts or updates `(key, value)` in `O(1)` time, promoting it to MRU and
/// returning the previous value if `key` was already present.
///
/// When full and inserting a new key, evicts the LRU entry in place without
/// allocating memory. If `capacity() == 0`, returns `None` without storing.
#owned(key, value)
pub fn[K : Eq + Hash, V] LruCache::set(
  self : LruCache[K, V],
  key : K,
  value : V,
) -> V? {
  guard self.max_cap > 0 else { None }
  let h = Hash::hash(key)
  let b = h & self.index_mask
  let s0 = self.bucket_slots.unsafe_get(b)
  if s0 != EMPTY_SLOT {
    let s = if self.bucket_hashes.unsafe_get(b) == h &&
      self.keys.unsafe_get(s0) == key {
      s0
    } else {
      self.find_slot_probe(key, h, b)
    }
    if s != EMPTY_SLOT {
      let old = self.vals.unsafe_get(s)
      self.vals.unsafe_set(s, value)
      if s != self.mru_head {
        self.promote_non_head(s)
      }
      return Some(old)
    }
  }
  self.insert_absent(key, value, h)
  None
}

///|
/// Inserts or updates `(key, value)` in `O(1)` time, returning
/// `Some((evicted_key, evicted_value))` if an LRU entry had to be evicted to
/// make room (or `Some((key, value))` if `capacity() == 0`).
#owned(key, value)
pub fn[K : Eq + Hash, V] LruCache::set_evicting(
  self : LruCache[K, V],
  key : K,
  value : V,
) -> (K, V)? {
  guard self.max_cap > 0 else { Some((key, value)) }
  let h = Hash::hash(key)
  let b = h & self.index_mask
  let s0 = self.bucket_slots.unsafe_get(b)
  if s0 != EMPTY_SLOT {
    let s = if self.bucket_hashes.unsafe_get(b) == h &&
      self.keys.unsafe_get(s0) == key {
      s0
    } else {
      self.find_slot_probe(key, h, b)
    }
    if s != EMPTY_SLOT {
      self.vals.unsafe_set(s, value)
      if s != self.mru_head {
        self.promote_non_head(s)
      }
      return None
    }
  }
  if self.len < self.max_cap {
    let s = self.alloc_slot()
    self.keys.unsafe_set(s, key)
    self.vals.unsafe_set(s, value)
    self.hashes.unsafe_set(s, h)
    self.index_insert(h, s)
    self.attach_front(s)
    self.len += 1
    self.ver += 1
    None
  } else {
    let s = self.lru_tail
    let old_k = self.keys.unsafe_get(s)
    let old_v = self.vals.unsafe_get(s)
    let old_h = self.hashes.unsafe_get(s)
    let old_b = self.find_bucket_by_slot(s, old_h)
    self.index_remove_bucket(old_b)
    self.keys.unsafe_set(s, key)
    self.vals.unsafe_set(s, value)
    self.hashes.unsafe_set(s, h)
    self.index_insert(h, s)
    self.promote_tail_to_front(s)
    self.bump_evict()
    self.ver += 1
    Some((old_k, old_v))
  }
}

///|
/// Returns the cached value for `key` (promoting to MRU on hit), or computes
/// `init()` on miss, caches the result (evicting LRU if full), and returns it.
#locals(init)
pub fn[K : Eq + Hash, V] LruCache::get_or_init(
  self : LruCache[K, V],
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
/// Single-lookup four-state atomic transition modeled after OCaml Jane Street
/// `Core` `change(k, (V?) -> V?)`:
/// - `None -> None`: no-op;
/// - `None -> Some(v)`: inserts `(k, v)` at MRU (evicting LRU if full);
/// - `Some(v) -> Some(v2)`: updates in place and promotes to MRU;
/// - `Some(v) -> None`: removes `k`.
#locals(f)
pub fn[K : Eq + Hash, V] LruCache::change(
  self : LruCache[K, V],
  key : K,
  f : (V?) -> V? raise?,
) -> Unit raise? {
  guard self.max_cap > 0 else {
    ignore(f(None))
    return
  }
  let h = Hash::hash(key)
  let b = self.find_bucket(key, h)
  let v0 = self.ver
  if b != EMPTY_SLOT {
    let s = self.bucket_slots.unsafe_get(b)
    let old_v = self.vals.unsafe_get(s)
    match f(Some(old_v)) {
      Some(new_v) =>
        if self.ver == v0 {
          self.vals.unsafe_set(s, new_v)
          if s != self.mru_head {
            self.promote_non_head(s)
          }
        } else {
          ignore(self.set(key, new_v))
        }
      None =>
        if self.ver == v0 {
          self.index_remove_bucket(b)
          self.unlink_slot(s)
          self.next.unsafe_set(s, self.free_head)
          self.free_head = s
          self.len -= 1
          self.ver += 1
        } else {
          ignore(self.remove(key))
        }
    }
  } else if f(None) is Some(new_v) {
    if self.ver == v0 {
      self.insert_absent(key, new_v, h)
    } else {
      ignore(self.set(key, new_v))
    }
  }
}

///|
/// Removes `key` in `O(1)` time and returns its value, or `None` if absent.
pub fn[K : Eq + Hash, V] LruCache::remove(self : LruCache[K, V], key : K) -> V? {
  let h = Hash::hash(key)
  let b = self.find_bucket(key, h)
  guard b != EMPTY_SLOT else { None }
  let s = self.bucket_slots.unsafe_get(b)
  let old_v = self.vals.unsafe_get(s)
  self.index_remove_bucket(b)
  self.unlink_slot(s)
  self.next.unsafe_set(s, self.free_head)
  self.free_head = s
  self.len -= 1
  self.ver += 1
  Some(old_v)
}

///|
/// Removes and returns the least-recently-used `(K, V)` entry in `O(1)` time,
/// or `None` if empty.
pub fn[K, V] LruCache::pop_lru(self : LruCache[K, V]) -> (K, V)? {
  let s = self.lru_tail
  guard s != EMPTY_SLOT else { None }
  let k = self.keys.unsafe_get(s)
  let v = self.vals.unsafe_get(s)
  let h = self.hashes.unsafe_get(s)
  let b = self.find_bucket_by_slot(s, h)
  self.index_remove_bucket(b)
  self.unlink_slot(s)
  self.next.unsafe_set(s, self.free_head)
  self.free_head = s
  self.len -= 1
  self.ver += 1
  Some((k, v))
}

///|
/// Returns the least-recently-used `(K, V)` entry without removing it or
/// changing order, or `None` if empty.
pub fn[K, V] LruCache::peek_lru(self : LruCache[K, V]) -> (K, V)? {
  let s = self.lru_tail
  guard s != EMPTY_SLOT else { None }
  Some((self.keys.unsafe_get(s), self.vals.unsafe_get(s)))
}

///|
/// Returns the most-recently-used `(K, V)` entry without removing it or
/// changing order, or `None` if empty.
pub fn[K, V] LruCache::peek_mru(self : LruCache[K, V]) -> (K, V)? {
  let s = self.mru_head
  guard s != EMPTY_SLOT else { None }
  Some((self.keys.unsafe_get(s), self.vals.unsafe_get(s)))
}

///|
/// Removes all entries in `O(index_cap)` time while retaining allocated
/// capacity and releasing stored key/value references for GC. Does not reset
/// `stats()`.
pub fn[K, V] LruCache::clear(self : LruCache[K, V]) -> Unit {
  if self.len > 0 {
    self.bucket_slots.fill(EMPTY_SLOT)
    self.keys = UninitializedArray::make(self.max_cap)
    self.vals = UninitializedArray::make(self.max_cap)
    self.mru_head = EMPTY_SLOT
    self.lru_tail = EMPTY_SLOT
    self.free_head = EMPTY_SLOT
    self.bump = 0
    self.len = 0
    self.ver += 1
  }
}

///|
fn[K, V] lru_append_to(src : LruCache[K, V], dst : Array[(K, V)]) -> Unit {
  guard src.len > 0 else { return }
  dst.reserve_capacity(dst.length() + src.len)
  let keys = src.keys
  let vals = src.vals
  let next_arr = src.next
  let mut cur = src.mru_head
  while cur != EMPTY_SLOT {
    dst.push((keys.unsafe_get(cur), vals.unsafe_get(cur)))
    cur = next_arr.unsafe_get(cur)
  }
}

///|
/// Appends all entries in MRU-to-LRU order into `dst` (Go-style caller-buffer
/// reuse).
pub fn[K, V] LruCache::append_to(
  self : LruCache[K, V],
  dst : Array[(K, V)],
) -> Unit {
  lru_append_to(self, dst)
}

///|
/// Moves all entries in MRU-to-LRU order into `dst` and clears the cache while
/// retaining its fixed arrays.
pub fn[K, V] LruCache::drain_into(
  self : LruCache[K, V],
  dst : Array[(K, V)],
) -> Unit {
  lru_append_to(self, dst)
  self.clear()
}

///|
/// Returns all entries in MRU-to-LRU order as a fresh `Array[(K, V)]`.
pub fn[K, V] LruCache::to_array(self : LruCache[K, V]) -> Array[(K, V)] {
  let out : Array[(K, V)] = Array(capacity=self.len)
  self.append_to(out)
  out
}

///|
/// Visits every `(K, V)` entry in MRU-to-LRU order without allocating an
/// iterator.
#locals(f)
pub fn[K, V] LruCache::each(
  self : LruCache[K, V],
  f : (K, V) -> Unit raise?,
) -> Unit raise? {
  let keys = self.keys
  let vals = self.vals
  let next_arr = self.next
  let mut cur = self.mru_head
  while cur != EMPTY_SLOT {
    let next = next_arr.unsafe_get(cur)
    f(keys.unsafe_get(cur), vals.unsafe_get(cur))
    cur = next
  }
}

///|
/// Returns a lazy iterator yielding `(K, V)` pairs in MRU-to-LRU order.
pub fn[K, V] LruCache::iter(self : LruCache[K, V]) -> Iter[(K, V)] {
  let mut cur = self.mru_head
  let keys = self.keys
  let vals = self.vals
  let next_arr = self.next
  Iter(
    fn() {
      guard cur != EMPTY_SLOT else { None }
      let res = (keys.unsafe_get(cur), vals.unsafe_get(cur))
      cur = next_arr.unsafe_get(cur)
      Some(res)
    },
    size_hint=self.len,
  )
}

///|
/// Returns a lazy key-value iterator yielding entries in MRU-to-LRU order.
pub fn[K, V] LruCache::iter2(self : LruCache[K, V]) -> Iter2[K, V] {
  Iter2(self.iter())
}

///|
/// Returns a lazy iterator yielding keys in MRU-to-LRU order.
pub fn[K, V] LruCache::keys(self : LruCache[K, V]) -> Iter[K] {
  let mut cur = self.mru_head
  let keys = self.keys
  let next_arr = self.next
  Iter(
    fn() {
      guard cur != EMPTY_SLOT else { None }
      let res = keys.unsafe_get(cur)
      cur = next_arr.unsafe_get(cur)
      Some(res)
    },
    size_hint=self.len,
  )
}

///|
/// Returns a lazy iterator yielding values in MRU-to-LRU order.
pub fn[K, V] LruCache::values(self : LruCache[K, V]) -> Iter[V] {
  let mut cur = self.mru_head
  let vals = self.vals
  let next_arr = self.next
  Iter(
    fn() {
      guard cur != EMPTY_SLOT else { None }
      let res = vals.unsafe_get(cur)
      cur = next_arr.unsafe_get(cur)
      Some(res)
    },
    size_hint=self.len,
  )
}

///|
pub impl[K : Eq, V : Eq] Eq for LruCache[K, V] with fn equal(self, other) {
  guard self.len == other.len else { false }
  let mut a = self.mru_head
  let mut b = other.mru_head
  while a != EMPTY_SLOT {
    guard self.keys.unsafe_get(a) == other.keys.unsafe_get(b) &&
      self.vals.unsafe_get(a) == other.vals.unsafe_get(b) else {
      return false
    }
    a = self.next.unsafe_get(a)
    b = other.next.unsafe_get(b)
  }
  true
}

///|
pub impl[K : @debug.Debug, V : @debug.Debug] @debug.Debug for LruCache[K, V] with fn to_repr(
  self,
) {
  @debug.Repr::opaque_("LruCache", Repr(self.to_array()))
}
