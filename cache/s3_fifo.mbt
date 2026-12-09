// SAFETY NOTE
// `keys` and `vals` are `UninitializedArray` pools of length `max_cap`, paired
// with flat `FixedArray[Int32]` SoA arrays `hashes`, `meta`, `prev`, and `next`
// of length `max_cap`. Every live slot `s` belongs to either the Small FIFO
// queue (`(meta[s] & QUEUE_MAIN) == 0`) or the Main FIFO queue
// (`(meta[s] & QUEUE_MAIN) != 0`), with a saturating 2-bit access frequency
// `meta[s] & 3` in `0..=3`. Cache hits only increment this 2-bit frequency and
// never unlink or relink queue nodes. The Ghost directory tracks evicted
// Small-queue 32-bit fingerprints (`fp != 0`) in a single 4-way
// set-associative FIFO table (`ghost_table`, 4 contiguous `Int32` slots per
// set = 16 bytes), giving loop-free `O(1)` lookup and eviction while retaining
// zero evicted `K` or `V` objects. Stats counters use split 30-bit/high-bit
// `Int32` pairs so hot paths incur zero `BigInt` allocations on `js`.

///|
const QUEUE_SMALL : Int32 = 0

///|
const QUEUE_MAIN : Int32 = 4

///|
#inline
fn ghost_fp(h : Int32) -> Int32 {
  if h == 0 {
    1
  } else {
    h
  }
}

///|
/// A fixed-capacity scan-resistant S3-FIFO cache (SOSP'23) backed by flat SoA
/// arrays with zero per-entry heap allocations after construction.
///
/// Partitions entries into a Small FIFO queue (~10% capacity, filtering
/// one-hit scans), a Main FIFO queue (~90% capacity, clock/second-chance
/// eviction using 2-bit saturating frequencies `0..=3`), and a compact
/// fingerprint-only Ghost ring (retaining zero evicted keys or values).
///
/// Unlike LRU caches, `get` performs **zero linked-list pointer mutations** on
/// cache hits — incrementing a saturating 2-bit counter at most three times
/// before becoming read-only on hot keys.
///
/// Keys must satisfy consistent `Eq` and `Hash` contracts (`a == b` implies
/// `a.hash() == b.hash()`).
///
/// # Example
/// ```mbt check
/// test {
///   let cache : @cache.S3FifoCache[String, Int32] = S3FifoCache(4)
///   ignore(cache.set("hot", 1))
///   assert_eq(cache.get("hot"), Some(1))
///   ignore(cache.set("s1", 10))
///   ignore(cache.set("s2", 20))
///   ignore(cache.set("s3", 30))
///   // Inserting a one-hit scan item evicts cold entries while "hot" survives.
///   ignore(cache.set("scan", 99))
///   assert_eq(cache.peek("hot"), Some(1))
/// }
/// ```
pub struct S3FifoCache[K, V] {
  priv mut keys : UninitializedArray[K]
  priv mut vals : UninitializedArray[V]
  priv hashes : FixedArray[Int32]
  priv meta : FixedArray[Int32]
  priv prev : FixedArray[Int32]
  priv next : FixedArray[Int32]
  priv bucket_slots : FixedArray[Int32]
  priv bucket_hashes : FixedArray[Int32]
  priv ghost_table : FixedArray[Int32]
  priv max_cap : Int32
  priv small_cap : Int32
  priv index_mask : Int32
  priv ghost_set_mask : Int32
  priv mut small_head : Int32
  priv mut small_tail : Int32
  priv mut small_len : Int32
  priv mut main_head : Int32
  priv mut main_tail : Int32
  priv mut main_len : Int32
  priv mut ghost_active : Int32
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
/// Creates an empty `S3FifoCache` with fixed maximum entry capacity `capacity`
/// (negative values are clamped to `0`; values above `2^27` are clamped to
/// `2^27`).
pub fn[K, V] S3FifoCache::S3FifoCache(capacity : Int32) -> S3FifoCache[K, V] {
  let max_cap = clamp_cache_cap(capacity)
  let small_cap = s3fifo_small_cap(max_cap)
  let main_cap = max_cap - small_cap
  let index_cap = cache_index_cap(max_cap)
  let table_len = if index_cap == 0 { 1 } else { index_cap }
  let index_mask = table_len - 1
  let ghost_sets = s3fifo_ghost_sets(main_cap)
  let ghost_table_len = if ghost_sets == 0 { 4 } else { ghost_sets << 2 }
  let ghost_set_mask = if ghost_sets == 0 { 0 } else { ghost_sets - 1 }
  {
    keys: UninitializedArray::make(max_cap),
    vals: UninitializedArray::make(max_cap),
    hashes: FixedArray::make(max_cap, 0),
    meta: FixedArray::make(max_cap, 0),
    prev: FixedArray::make(max_cap, EMPTY_SLOT),
    next: FixedArray::make(max_cap, EMPTY_SLOT),
    bucket_slots: FixedArray::make(table_len, EMPTY_SLOT),
    bucket_hashes: FixedArray::make(table_len, 0),
    ghost_table: FixedArray::make(ghost_table_len, 0),
    max_cap,
    small_cap,
    index_mask,
    ghost_set_mask,
    small_head: EMPTY_SLOT,
    small_tail: EMPTY_SLOT,
    small_len: 0,
    main_head: EMPTY_SLOT,
    main_tail: EMPTY_SLOT,
    main_len: 0,
    ghost_active: 0,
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
pub fn[K, V] S3FifoCache::length(self : S3FifoCache[K, V]) -> Int32 {
  self.len
}

///|
/// Returns the fixed maximum entry capacity in `O(1)` time.
#inline
pub fn[K, V] S3FifoCache::capacity(self : S3FifoCache[K, V]) -> Int32 {
  self.max_cap
}

///|
/// Returns `true` if `length() == 0`.
#inline
pub fn[K, V] S3FifoCache::is_empty(self : S3FifoCache[K, V]) -> Bool {
  self.len == 0
}

///|
/// Returns `true` if `length() == capacity()`.
#inline
pub fn[K, V] S3FifoCache::is_full(self : S3FifoCache[K, V]) -> Bool {
  self.len == self.max_cap
}

///|
/// Returns the current number of entries residing in the Small FIFO queue.
#inline
pub fn[K, V] S3FifoCache::small_length(self : S3FifoCache[K, V]) -> Int32 {
  self.small_len
}

///|
/// Returns the current number of entries residing in the Main FIFO queue.
#inline
pub fn[K, V] S3FifoCache::main_length(self : S3FifoCache[K, V]) -> Int32 {
  self.main_len
}

///|
/// Returns the number of active evicted-key fingerprints currently tracked in
/// the Ghost ring.
#inline
pub fn[K, V] S3FifoCache::ghost_length(self : S3FifoCache[K, V]) -> Int32 {
  self.ghost_active
}

///|
/// Returns a snapshot of recorded `hits`, `misses`, and `evictions`.
pub fn[K, V] S3FifoCache::stats(self : S3FifoCache[K, V]) -> CacheStats {
  {
    hits: combine_stat(self.hit_lo, self.hit_hi),
    misses: combine_stat(self.miss_lo, self.miss_hi),
    evictions: combine_stat(self.evict_lo, self.evict_hi),
  }
}

///|
/// Resets recorded hit, miss, and eviction counters to `0`.
pub fn[K, V] S3FifoCache::reset_stats(self : S3FifoCache[K, V]) -> Unit {
  self.hit_lo = 0
  self.hit_hi = 0
  self.miss_lo = 0
  self.miss_hi = 0
  self.evict_lo = 0
  self.evict_hi = 0
}

///|
#inline
fn[K, V] S3FifoCache::bump_hit(self : S3FifoCache[K, V]) -> Unit {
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
fn[K, V] S3FifoCache::bump_miss(self : S3FifoCache[K, V]) -> Unit {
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
fn[K, V] S3FifoCache::bump_evict(self : S3FifoCache[K, V]) -> Unit {
  let n = self.evict_lo + 1
  if n < STAT_CARRY {
    self.evict_lo = n
  } else {
    self.evict_lo = 0
    self.evict_hi += 1
  }
}

///|
/// Cold linear-probe fallback after home bucket `home_b` collided.
#inline(never)
fn[K : Eq, V] S3FifoCache::find_slot_probe(
  self : S3FifoCache[K, V],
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
/// Returns the hash bucket index holding `key`, or `-1` if absent.
fn[K : Eq, V] S3FifoCache::find_bucket(
  self : S3FifoCache[K, V],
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
#inline
fn[K, V] S3FifoCache::index_insert(
  self : S3FifoCache[K, V],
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
/// Tombstone-free backward-shift deletion on the entry hash index.
fn[K, V] S3FifoCache::index_remove_bucket(
  self : S3FifoCache[K, V],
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
#inline
fn[K, V] S3FifoCache::find_bucket_by_slot(
  self : S3FifoCache[K, V],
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
/// Checks the 4-way FIFO Ghost set for `fp` in a single 16-byte contiguous
/// slice; if present, compacts the set, decrements `ghost_active`, and returns
/// `true` so the caller admits the key directly into Main.
#inline
fn[K, V] S3FifoCache::ghost_take(self : S3FifoCache[K, V], fp : Int32) -> Bool {
  let base = (fp & self.ghost_set_mask) << 2
  let gt = self.ghost_table
  let g0 = gt.unsafe_get(base)
  guard g0 != 0 else { false }
  let g1 = gt.unsafe_get(base + 1)
  let g2 = gt.unsafe_get(base + 2)
  let g3 = gt.unsafe_get(base + 3)
  if g0 == fp {
    gt.unsafe_set(base, g1)
    gt.unsafe_set(base + 1, g2)
    gt.unsafe_set(base + 2, g3)
    gt.unsafe_set(base + 3, 0)
    self.ghost_active -= 1
    true
  } else if g1 == fp {
    gt.unsafe_set(base + 1, g2)
    gt.unsafe_set(base + 2, g3)
    gt.unsafe_set(base + 3, 0)
    self.ghost_active -= 1
    true
  } else if g2 == fp {
    gt.unsafe_set(base + 2, g3)
    gt.unsafe_set(base + 3, 0)
    self.ghost_active -= 1
    true
  } else if g3 == fp {
    gt.unsafe_set(base + 3, 0)
    self.ghost_active -= 1
    true
  } else {
    false
  }
}

///|
/// Pushes an evicted Small-queue fingerprint into its 4-way FIFO Ghost set
/// (single 16-byte contiguous line, zero loops, deduplicating in place).
#inline
fn[K, V] S3FifoCache::ghost_push(self : S3FifoCache[K, V], fp : Int32) -> Unit {
  let base = (fp & self.ghost_set_mask) << 2
  let gt = self.ghost_table
  let g0 = gt.unsafe_get(base)
  let g1 = gt.unsafe_get(base + 1)
  let g2 = gt.unsafe_get(base + 2)
  let g3 = gt.unsafe_get(base + 3)
  if g0 == fp || g1 == fp || g2 == fp || g3 == fp {
    return
  }
  if g3 == 0 {
    self.ghost_active += 1
  }
  gt.unsafe_set(base + 3, g2)
  gt.unsafe_set(base + 2, g1)
  gt.unsafe_set(base + 1, g0)
  gt.unsafe_set(base, fp)
}

///|
#inline
fn[K, V] S3FifoCache::small_push_back(
  self : S3FifoCache[K, V],
  s : Int32,
) -> Unit {
  let old_tail = self.small_tail
  self.prev.unsafe_set(s, old_tail)
  self.next.unsafe_set(s, EMPTY_SLOT)
  if old_tail == EMPTY_SLOT {
    self.small_head = s
  } else {
    self.next.unsafe_set(old_tail, s)
  }
  self.small_tail = s
  self.small_len += 1
}

///|
#inline
fn[K, V] S3FifoCache::small_pop_front(self : S3FifoCache[K, V]) -> Int32 {
  let s = self.small_head
  let n = self.next.unsafe_get(s)
  self.small_head = n
  if n == EMPTY_SLOT {
    self.small_tail = EMPTY_SLOT
  } else {
    self.prev.unsafe_set(n, EMPTY_SLOT)
  }
  self.small_len -= 1
  s
}

///|
#inline
fn[K, V] S3FifoCache::main_push_back(
  self : S3FifoCache[K, V],
  s : Int32,
) -> Unit {
  let old_tail = self.main_tail
  self.prev.unsafe_set(s, old_tail)
  self.next.unsafe_set(s, EMPTY_SLOT)
  if old_tail == EMPTY_SLOT {
    self.main_head = s
  } else {
    self.next.unsafe_set(old_tail, s)
  }
  self.main_tail = s
  self.main_len += 1
}

///|
#inline
fn[K, V] S3FifoCache::main_pop_front(self : S3FifoCache[K, V]) -> Int32 {
  let s = self.main_head
  let n = self.next.unsafe_get(s)
  self.main_head = n
  if n == EMPTY_SLOT {
    self.main_tail = EMPTY_SLOT
  } else {
    self.prev.unsafe_set(n, EMPTY_SLOT)
  }
  self.main_len -= 1
  s
}

///|
/// Unlinks an arbitrary live slot `s` from whichever queue (Small or Main)
/// currently owns it.
fn[K, V] S3FifoCache::unlink_slot(self : S3FifoCache[K, V], s : Int32) -> Unit {
  let prev_arr = self.prev
  let next_arr = self.next
  let p = prev_arr.unsafe_get(s)
  let n = next_arr.unsafe_get(s)
  if (self.meta.unsafe_get(s) & QUEUE_MAIN) == 0 {
    if p == EMPTY_SLOT {
      self.small_head = n
    } else {
      next_arr.unsafe_set(p, n)
    }
    if n == EMPTY_SLOT {
      self.small_tail = p
    } else {
      prev_arr.unsafe_set(n, p)
    }
    self.small_len -= 1
  } else {
    if p == EMPTY_SLOT {
      self.main_head = n
    } else {
      next_arr.unsafe_set(p, n)
    }
    if n == EMPTY_SLOT {
      self.main_tail = p
    } else {
      prev_arr.unsafe_set(n, p)
    }
    self.main_len -= 1
  }
}

///|
#inline
fn[K, V] S3FifoCache::alloc_slot(self : S3FifoCache[K, V]) -> Int32 {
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
/// Runs SOSP'23 S3-FIFO eviction when the cache is full (`len == max_cap`),
/// unlinking and returning the victim slot index after removing it from the
/// hash index (and recording Small-queue victims in the Ghost ring).
#inline(never)
fn[K, V] S3FifoCache::evict_one_slot(self : S3FifoCache[K, V]) -> Int32 {
  for ;; {
    if self.small_cap > 0 && self.small_len >= self.small_cap {
      let s = self.small_pop_front()
      let f = self.meta.unsafe_get(s) & 3
      if f > 0 {
        self.meta.unsafe_set(s, QUEUE_MAIN)
        self.main_push_back(s)
      } else {
        let old_h = self.hashes.unsafe_get(s)
        let old_b = self.find_bucket_by_slot(s, old_h)
        self.index_remove_bucket(old_b)
        self.ghost_push(ghost_fp(old_h))
        break s
      }
    } else {
      let s = self.main_pop_front()
      let f = self.meta.unsafe_get(s) & 3
      if f > 0 {
        self.meta.unsafe_set(s, QUEUE_MAIN | s3fifo_dec_freq(f))
        self.main_push_back(s)
      } else {
        let old_h = self.hashes.unsafe_get(s)
        let old_b = self.find_bucket_by_slot(s, old_h)
        self.index_remove_bucket(old_b)
        break s
      }
    }
  }
}

///|
/// Inserts a key known to be absent (with precomputed hash `h`), evicting one
/// S3-FIFO victim slot in place if full. Caller must ensure `self.max_cap > 0`.
fn[K, V] S3FifoCache::insert_absent(
  self : S3FifoCache[K, V],
  key : K,
  value : V,
  h : Int32,
) -> Unit {
  let to_main = self.small_cap == 0 || self.ghost_take(ghost_fp(h))
  let s = if self.len < self.max_cap {
    self.len += 1
    self.alloc_slot()
  } else {
    self.bump_evict()
    self.evict_one_slot()
  }
  self.keys.unsafe_set(s, key)
  self.vals.unsafe_set(s, value)
  self.hashes.unsafe_set(s, h)
  self.index_insert(h, s)
  if to_main {
    self.meta.unsafe_set(s, QUEUE_MAIN)
    self.main_push_back(s)
  } else {
    self.meta.unsafe_set(s, QUEUE_SMALL)
    self.small_push_back(s)
  }
  self.ver += 1
}

///|
/// Returns `true` if `key` is present without changing frequency or stats.
pub fn[K : Eq + Hash, V] S3FifoCache::contains(
  self : S3FifoCache[K, V],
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
/// Looks up `key` in `O(1)` time without changing frequency counters or
/// `stats()`.
pub fn[K : Eq + Hash, V] S3FifoCache::peek(
  self : S3FifoCache[K, V],
  key : K,
) -> V? {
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
/// Looks up `key` in `O(1)` time, saturating its 2-bit frequency counter
/// (`0..=3`, zero linked-list mutation) and recording a hit or miss in
/// `stats()`.
pub fn[K : Eq + Hash, V] S3FifoCache::get(
  self : S3FifoCache[K, V],
  key : K,
) -> V? {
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
  let m = self.meta.unsafe_get(s)
  let f = m & 3
  let nf = s3fifo_inc_freq(f)
  if nf != f {
    self.meta.unsafe_set(s, (m & QUEUE_MAIN) | nf)
  }
  Some(self.vals.unsafe_get(s))
}

///|
/// Inserts or updates `(key, value)` in amortized `O(1)` time, returning the
/// previous value if `key` was already present.
///
/// Updating an existing key increments its 2-bit frequency up to `3`. Inserting
/// a new key admits it to Main on a Ghost hit or to Small otherwise, evicting a
/// victim slot in place when full. If `capacity() == 0`, returns `None`.
#owned(key, value)
pub fn[K : Eq + Hash, V] S3FifoCache::set(
  self : S3FifoCache[K, V],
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
      let m = self.meta.unsafe_get(s)
      let f = m & 3
      let nf = s3fifo_inc_freq(f)
      if nf != f {
        self.meta.unsafe_set(s, (m & QUEUE_MAIN) | nf)
      }
      return Some(old)
    }
  }
  self.insert_absent(key, value, h)
  None
}

///|
/// Inserts or updates `(key, value)` in amortized `O(1)` time, returning
/// `Some((evicted_key, evicted_value))` if an entry was evicted to make room
/// (or `Some((key, value))` if `capacity() == 0`).
#owned(key, value)
pub fn[K : Eq + Hash, V] S3FifoCache::set_evicting(
  self : S3FifoCache[K, V],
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
      let m = self.meta.unsafe_get(s)
      let f = m & 3
      let nf = s3fifo_inc_freq(f)
      if nf != f {
        self.meta.unsafe_set(s, (m & QUEUE_MAIN) | nf)
      }
      return None
    }
  }
  let to_main = self.small_cap == 0 || self.ghost_take(ghost_fp(h))
  if self.len < self.max_cap {
    let s = self.alloc_slot()
    self.len += 1
    self.keys.unsafe_set(s, key)
    self.vals.unsafe_set(s, value)
    self.hashes.unsafe_set(s, h)
    self.index_insert(h, s)
    if to_main {
      self.meta.unsafe_set(s, QUEUE_MAIN)
      self.main_push_back(s)
    } else {
      self.meta.unsafe_set(s, QUEUE_SMALL)
      self.small_push_back(s)
    }
    self.ver += 1
    None
  } else {
    let s = self.evict_one_slot()
    let old_k = self.keys.unsafe_get(s)
    let old_v = self.vals.unsafe_get(s)
    self.keys.unsafe_set(s, key)
    self.vals.unsafe_set(s, value)
    self.hashes.unsafe_set(s, h)
    self.index_insert(h, s)
    if to_main {
      self.meta.unsafe_set(s, QUEUE_MAIN)
      self.main_push_back(s)
    } else {
      self.meta.unsafe_set(s, QUEUE_SMALL)
      self.small_push_back(s)
    }
    self.bump_evict()
    self.ver += 1
    Some((old_k, old_v))
  }
}

///|
/// Returns the cached value for `key` (updating its 2-bit frequency on hit),
/// or computes `init()` on miss, caches the result, and returns it.
#locals(init)
pub fn[K : Eq + Hash, V] S3FifoCache::get_or_init(
  self : S3FifoCache[K, V],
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
/// - `None -> Some(v)`: inserts `(k, v)` (evicting if full);
/// - `Some(v) -> Some(v2)`: updates in place and bumps frequency;
/// - `Some(v) -> None`: removes `k`.
#locals(f)
pub fn[K : Eq + Hash, V] S3FifoCache::change(
  self : S3FifoCache[K, V],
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
          let m = self.meta.unsafe_get(s)
          let fr = m & 3
          let nf = s3fifo_inc_freq(fr)
          if nf != fr {
            self.meta.unsafe_set(s, (m & QUEUE_MAIN) | nf)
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
pub fn[K : Eq + Hash, V] S3FifoCache::remove(
  self : S3FifoCache[K, V],
  key : K,
) -> V? {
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
/// Removes all cached entries and Ghost fingerprints in `O(index_cap)` time
/// while retaining allocated capacity and releasing stored key/value references
/// for GC. Does not reset `stats()`.
pub fn[K, V] S3FifoCache::clear(self : S3FifoCache[K, V]) -> Unit {
  if self.len > 0 {
    self.bucket_slots.fill(EMPTY_SLOT)
    self.keys = UninitializedArray::make(self.max_cap)
    self.vals = UninitializedArray::make(self.max_cap)
    self.small_head = EMPTY_SLOT
    self.small_tail = EMPTY_SLOT
    self.small_len = 0
    self.main_head = EMPTY_SLOT
    self.main_tail = EMPTY_SLOT
    self.main_len = 0
    self.free_head = EMPTY_SLOT
    self.bump = 0
    self.len = 0
    self.ver += 1
  }
  if self.ghost_active > 0 {
    self.ghost_table.fill(0)
    self.ghost_active = 0
  }
}

///|
fn[K, V] s3fifo_append_to(src : S3FifoCache[K, V], dst : Array[(K, V)]) -> Unit {
  guard src.len > 0 else { return }
  dst.reserve_capacity(dst.length() + src.len)
  let keys = src.keys
  let vals = src.vals
  let next_arr = src.next
  let mut cur = src.small_head
  while cur != EMPTY_SLOT {
    dst.push((keys.unsafe_get(cur), vals.unsafe_get(cur)))
    cur = next_arr.unsafe_get(cur)
  }
  cur = src.main_head
  while cur != EMPTY_SLOT {
    dst.push((keys.unsafe_get(cur), vals.unsafe_get(cur)))
    cur = next_arr.unsafe_get(cur)
  }
}

///|
/// Appends all cached entries into `dst` (Small FIFO oldest-to-newest followed
/// by Main FIFO oldest-to-newest, Go-style caller-buffer reuse).
pub fn[K, V] S3FifoCache::append_to(
  self : S3FifoCache[K, V],
  dst : Array[(K, V)],
) -> Unit {
  s3fifo_append_to(self, dst)
}

///|
/// Moves all cached entries into `dst` (Small FIFO followed by Main FIFO) and
/// clears the cache (including Ghost fingerprints) while retaining its fixed
/// arrays.
pub fn[K, V] S3FifoCache::drain_into(
  self : S3FifoCache[K, V],
  dst : Array[(K, V)],
) -> Unit {
  s3fifo_append_to(self, dst)
  self.clear()
}

///|
/// Returns all cached entries (Small FIFO followed by Main FIFO) as a fresh
/// `Array[(K, V)]`.
pub fn[K, V] S3FifoCache::to_array(self : S3FifoCache[K, V]) -> Array[(K, V)] {
  let out : Array[(K, V)] = Array(capacity=self.len)
  self.append_to(out)
  out
}

///|
/// Visits every `(K, V)` entry (Small FIFO oldest-to-newest followed by Main
/// FIFO oldest-to-newest) without allocating an iterator.
#locals(f)
pub fn[K, V] S3FifoCache::each(
  self : S3FifoCache[K, V],
  f : (K, V) -> Unit raise?,
) -> Unit raise? {
  let keys = self.keys
  let vals = self.vals
  let next_arr = self.next
  let mut cur = self.small_head
  while cur != EMPTY_SLOT {
    let next = next_arr.unsafe_get(cur)
    f(keys.unsafe_get(cur), vals.unsafe_get(cur))
    cur = next
  }
  cur = self.main_head
  while cur != EMPTY_SLOT {
    let next = next_arr.unsafe_get(cur)
    f(keys.unsafe_get(cur), vals.unsafe_get(cur))
    cur = next
  }
}

///|
/// Returns a lazy iterator yielding `(K, V)` pairs (Small FIFO oldest-to-newest
/// followed by Main FIFO oldest-to-newest).
pub fn[K, V] S3FifoCache::iter(self : S3FifoCache[K, V]) -> Iter[(K, V)] {
  let mut in_main = self.small_head == EMPTY_SLOT
  let mut cur = if in_main { self.main_head } else { self.small_head }
  let main_head = self.main_head
  let keys = self.keys
  let vals = self.vals
  let next_arr = self.next
  Iter(
    fn() {
      guard cur != EMPTY_SLOT else { None }
      let res = (keys.unsafe_get(cur), vals.unsafe_get(cur))
      cur = next_arr.unsafe_get(cur)
      if cur == EMPTY_SLOT && !in_main {
        in_main = true
        cur = main_head
      }
      Some(res)
    },
    size_hint=self.len,
  )
}

///|
/// Returns a lazy key-value iterator yielding entries (Small FIFO followed by
/// Main FIFO).
pub fn[K, V] S3FifoCache::iter2(self : S3FifoCache[K, V]) -> Iter2[K, V] {
  Iter2(self.iter())
}

///|
/// Returns a lazy iterator yielding keys (Small FIFO followed by Main FIFO).
pub fn[K, V] S3FifoCache::keys(self : S3FifoCache[K, V]) -> Iter[K] {
  let mut in_main = self.small_head == EMPTY_SLOT
  let mut cur = if in_main { self.main_head } else { self.small_head }
  let main_head = self.main_head
  let keys = self.keys
  let next_arr = self.next
  Iter(
    fn() {
      guard cur != EMPTY_SLOT else { None }
      let res = keys.unsafe_get(cur)
      cur = next_arr.unsafe_get(cur)
      if cur == EMPTY_SLOT && !in_main {
        in_main = true
        cur = main_head
      }
      Some(res)
    },
    size_hint=self.len,
  )
}

///|
/// Returns a lazy iterator yielding values (Small FIFO followed by Main FIFO).
pub fn[K, V] S3FifoCache::values(self : S3FifoCache[K, V]) -> Iter[V] {
  let mut in_main = self.small_head == EMPTY_SLOT
  let mut cur = if in_main { self.main_head } else { self.small_head }
  let main_head = self.main_head
  let vals = self.vals
  let next_arr = self.next
  Iter(
    fn() {
      guard cur != EMPTY_SLOT else { None }
      let res = vals.unsafe_get(cur)
      cur = next_arr.unsafe_get(cur)
      if cur == EMPTY_SLOT && !in_main {
        in_main = true
        cur = main_head
      }
      Some(res)
    },
    size_hint=self.len,
  )
}

///|
pub impl[K : Eq, V : Eq] Eq for S3FifoCache[K, V] with fn equal(self, other) {
  guard self.len == other.len && self.small_len == other.small_len else {
    false
  }
  let mut a = self.small_head
  let mut b = other.small_head
  while a != EMPTY_SLOT {
    guard self.keys.unsafe_get(a) == other.keys.unsafe_get(b) &&
      self.vals.unsafe_get(a) == other.vals.unsafe_get(b) else {
      return false
    }
    a = self.next.unsafe_get(a)
    b = other.next.unsafe_get(b)
  }
  a = self.main_head
  b = other.main_head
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
pub impl[K : @debug.Debug, V : @debug.Debug] @debug.Debug for S3FifoCache[K, V] with fn to_repr(
  self,
) {
  @debug.Repr::opaque_("S3FifoCache", Repr(self.to_array()))
}
