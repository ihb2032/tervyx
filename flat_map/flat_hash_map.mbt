// SAFETY NOTE
// When `cap > 0`, `cap` is a power of two >= 16, `mask == cap - 1`,
// `ctrl.length() == cap + GROUP_WIDTH` (the trailing 16 bytes mirror
// `ctrl[0..<16]` for wrap-free 16-byte SIMD loads), and
// `keys_buf.length() == vals_buf.length() == cap`. A bucket `i < cap` holds
// initialized `keys_buf[i]` and `vals_buf[i]` if and only if
// `(ctrl[i] & 0x80) == 0` (7-bit H2 tag). The formally proved 7/8 load cap
// guarantees at least one `CTRL_EMPTY` slot in every non-empty table so every
// probe loop terminates.

///|
const GROUP_WIDTH : Int32 = 16

///|
const CTRL_EMPTY : Byte = b'\x80'

///|
const CTRL_DELETED : Byte = b'\xFE'

///|
/// Computes the 7/8 SwissTable max load for `cap >= 16`.
///
/// Formally proved to satisfy `0 < result < cap`, guaranteeing at least one
/// `CTRL_EMPTY` slot in every table so open-addressing probe loops terminate.
fn max_load_for(
  cap : Int32,
) -> Int32 where {
  proof_require: cap >= 16,
  proof_ensure: res => swiss_max_load_ok(cap, res),
} {
  cap - cap / 8
}

///|
fn grow_pow2_cap(
  cap : Int32,
  min_entries : Int32,
) -> Int32 where {
  proof_require: cap >= 16,
  proof_require: min_entries > 0,
  proof_decrease: swiss_grow_measure(cap, min_entries),
  proof_ensure: res => next_pow2_cap_ok(min_entries, res),
} {
  if max_load_for(cap) >= min_entries {
    cap
  } else {
    grow_pow2_cap(cap * 2, min_entries)
  }
}

///|
/// Computes the smallest power-of-two capacity `>= 16` whose 7/8 load
/// accommodates `min_entries` (or `0` when `min_entries <= 0`).
fn next_pow2_cap(
  min_entries : Int32,
) -> Int32 where {
  proof_ensure: res => next_pow2_cap_ok(min_entries, res),
} {
  if min_entries <= 0 {
    0
  } else {
    grow_pow2_cap(16, min_entries)
  }
}

///|
fn max_cap(
  entries_len : Int32,
  capacity : Int32,
) -> Int32 where {
  proof_require: entries_len >= 0,
  proof_ensure: res => res >= 0 && res >= entries_len && res >= capacity,
} {
  if entries_len > capacity {
    entries_len
  } else {
    capacity
  }
}

///|
fn[K : Hash] hash_key(key : K) -> UInt32 {
  // Single-multiply 32-bit Fibonacci/bijection mixer: mixes all 32 bits from
  // `key.hash()` into both H1 (upper bits) and H2 (low 7 bits) natively in
  // 32-bit registers across wasm, wasm-gc, js, and native.
  let h = key.hash().reinterpret_as_uint()
  let m = (h ^ (h >> 16)) * 0x45D9F3BU
  m ^ (m >> 16)
}

///|
fn h2_tag(h : UInt32) -> Byte {
  (h & 0x7FU).to_byte()
}

///|
fn h1_index(h : UInt32, mask : Int32) -> Int32 {
  (h >> 7).reinterpret_as_int() & mask
}

///|
/// High-performance open-addressed SwissTable hash map using 16-byte control
/// metadata probing (`V128` SIMD on `wasm`/`native`, tight scalar on
/// `wasm-gc`/`js`) and flat Structure-of-Arrays (SoA) storage.
///
/// Inspired by Google Abseil `flat_hash_map`, Meta Folly `F14`, and Rust
/// `hashbrown::HashMap`.
///
/// Note: Keys must satisfy consistent `Eq` and `Hash` (`a == b` implies
/// `a.hash() == b.hash()`). Floating-point `NaN` keys violate reflexivity and
/// should not be used as keys.
///
/// # Example
/// ```mbt check
/// test {
///   let m = @flat_map.FlatHashMap([(1, "a"), (2, "b")])
///   debug_inspect(m.get(1), content="Some(\"a\")")
///   assert_eq(m.set(2, "B"), Some("b"))
///   assert_eq(m.length(), 2)
/// }
/// ```
pub struct FlatHashMap[K, V] {
  priv mut ctrl : FixedArray[Byte]
  priv mut keys_buf : UninitializedArray[K]
  priv mut vals_buf : UninitializedArray[V]
  priv mut cap : Int32
  priv mut mask : Int32
  priv mut len : Int32
  priv mut growth_left : Int32
}

///|
fn[K, V] FlatHashMap::empty(capacity~ : Int32 = 0) -> FlatHashMap[K, V] {
  let cap = next_pow2_cap(capacity)
  if cap == 0 {
    {
      ctrl: FixedArray::make(0, CTRL_EMPTY),
      keys_buf: UninitializedArray::make(0),
      vals_buf: UninitializedArray::make(0),
      cap: 0,
      mask: 0,
      len: 0,
      growth_left: 0,
    }
  } else {
    {
      ctrl: FixedArray::make(cap + GROUP_WIDTH, CTRL_EMPTY),
      keys_buf: UninitializedArray::make(cap),
      vals_buf: UninitializedArray::make(cap),
      cap,
      mask: cap - 1,
      len: 0,
      growth_left: max_load_for(cap),
    }
  }
}

///|
/// Creates a `FlatHashMap` populated from `entries`, optionally pre-allocating
/// bucket capacity for at least `capacity` entries without reallocating.
///
/// Duplicate keys keep the last value in input order.
#alias(from_array)
pub fn[K : Hash + Eq, V] FlatHashMap::FlatHashMap(
  entries : ArrayView[(K, V)],
  capacity~ : Int32 = 0,
) -> FlatHashMap[K, V] {
  let map : FlatHashMap[K, V] = FlatHashMap::empty(
    capacity=max_cap(entries.length(), capacity),
  )
  for pair in entries {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

///|
/// Creates a `FlatHashMap` by collecting `(key, value)` pairs from `iter`.
pub fn[K : Hash + Eq, V] FlatHashMap::from_iter(
  iter : Iter[(K, V)],
) -> FlatHashMap[K, V] {
  let map : FlatHashMap[K, V] = FlatHashMap::empty()
  for pair in iter {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

///|
/// Returns the number of entries stored in this map in `O(1)` time.
pub fn[K, V] FlatHashMap::length(self : FlatHashMap[K, V]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the map contains no entries.
pub fn[K, V] FlatHashMap::is_empty(self : FlatHashMap[K, V]) -> Bool {
  self.len == 0
}

///|
/// Returns the number of allocated bucket slots (`0` or a power of two `>= 16`).
pub fn[K, V] FlatHashMap::capacity(self : FlatHashMap[K, V]) -> Int32 {
  self.cap
}

///|
fn[K, V] FlatHashMap::set_ctrl(
  self : FlatHashMap[K, V],
  idx : Int32,
  tag : Byte,
) -> Unit {
  self.ctrl.unsafe_set(idx, tag)
  if idx < GROUP_WIDTH {
    self.ctrl.unsafe_set(self.cap + idx, tag)
  }
}

///|
fn[K : Hash, V] FlatHashMap::rehash(
  self : FlatHashMap[K, V],
  new_cap : Int32,
) -> Unit {
  let old_ctrl = self.ctrl
  let old_keys = self.keys_buf
  let old_vals = self.vals_buf
  let old_cap = self.cap
  self.ctrl = FixedArray::make(new_cap + GROUP_WIDTH, CTRL_EMPTY)
  self.keys_buf = UninitializedArray::make(new_cap)
  self.vals_buf = UninitializedArray::make(new_cap)
  self.cap = new_cap
  self.mask = new_cap - 1
  self.growth_left = max_load_for(new_cap) - self.len
  for i in 0..<old_cap {
    if (old_ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = old_keys[i]
      let h = hash_key(k)
      let dst = self.find_insert_slot(h)
      self.set_ctrl(dst, h2_tag(h))
      self.keys_buf[dst] = k
      self.vals_buf[dst] = old_vals[i]
    }
  }
}

///|
fn[K : Hash, V] FlatHashMap::ensure_space_for_insert(
  self : FlatHashMap[K, V],
) -> Unit {
  if self.cap == 0 {
    self.rehash(16)
  } else if self.growth_left == 0 {
    // Rehash in place when tombstones dominate; otherwise double capacity.
    if self.len < max_load_for(self.cap) / 2 {
      self.rehash(self.cap)
    } else {
      self.rehash(self.cap << 1)
    }
  }
}

///|
fn[K, V] FlatHashMap::erase_slot(self : FlatHashMap[K, V], idx : Int32) -> Unit {
  if can_erase_to_empty(self.ctrl, idx, self.mask) {
    self.set_ctrl(idx, CTRL_EMPTY)
    self.growth_left += 1
  } else {
    self.set_ctrl(idx, CTRL_DELETED)
  }
  self.len -= 1
}

///|
/// Ensures the table can hold at least `additional` more entries without
/// reallocating.
pub fn[K : Hash, V] FlatHashMap::reserve(
  self : FlatHashMap[K, V],
  additional : Int32,
) -> Unit {
  guard additional > 0 else { () }
  let required = self.len + additional
  let target_cap = next_pow2_cap(required)
  if target_cap > self.cap {
    self.rehash(target_cap)
  } else if required > self.len + self.growth_left {
    self.rehash(self.cap)
  }
}

///|
/// Shrinks backing storage to the smallest power-of-two capacity that fits
/// current entries (or `0` if empty).
pub fn[K : Hash, V] FlatHashMap::shrink_to_fit(
  self : FlatHashMap[K, V],
) -> Unit {
  guard self.len > 0 else {
    self.ctrl = FixedArray::make(0, CTRL_EMPTY)
    self.keys_buf = UninitializedArray::make(0)
    self.vals_buf = UninitializedArray::make(0)
    self.cap = 0
    self.mask = 0
    self.growth_left = 0
  }
  let target_cap = next_pow2_cap(self.len)
  if target_cap < self.cap {
    self.rehash(target_cap)
  }
}

///|
/// Returns `true` if `key` exists in this map in expected `O(1)` time.
pub fn[K : Hash + Eq, V] FlatHashMap::contains(
  self : FlatHashMap[K, V],
  key : K,
) -> Bool {
  guard self.len > 0 else { false }
  self.find_slot(key, hash_key(key)) >= 0
}

///|
/// Returns the value associated with `key` in expected `O(1)` time, or `None`
/// if absent.
pub fn[K : Hash + Eq, V] FlatHashMap::get(
  self : FlatHashMap[K, V],
  key : K,
) -> V? {
  guard self.len > 0 else { None }
  let idx = self.find_slot(key, hash_key(key))
  if idx >= 0 {
    Some(self.vals_buf[idx])
  } else {
    None
  }
}

///|
fn[K : Hash, V] FlatHashMap::insert_prepared(
  self : FlatHashMap[K, V],
  h : UInt32,
  prepared_idx : Int32,
  key : K,
  val : V,
) -> Unit {
  let idx = if self.growth_left == 0 {
    self.ensure_space_for_insert()
    self.find_insert_slot(h)
  } else {
    prepared_idx
  }
  if self.ctrl.unsafe_get(idx) == CTRL_EMPTY {
    self.growth_left -= 1
  }
  self.set_ctrl(idx, h2_tag(h))
  self.keys_buf[idx] = key
  self.vals_buf[idx] = val
  self.len += 1
}

///|
/// Inserts or updates `key` with `value` in amortized `O(1)` time, returning
/// the previous value if `key` was already present.
pub fn[K : Hash + Eq, V] FlatHashMap::set(
  self : FlatHashMap[K, V],
  key : K,
  value : V,
) -> V? {
  let h = hash_key(key)
  if self.cap == 0 {
    self.insert_prepared(h, 0, key, value)
    return None
  }
  let pos = self.find_or_prepare_insert(key, h)
  if pos >= 0 {
    let prev = self.vals_buf[pos]
    self.vals_buf[pos] = value
    return Some(prev)
  }
  self.insert_prepared(h, -(pos + 1), key, value)
  None
}

///|
fn[K : Hash + Eq, V] FlatHashMap::insert_if_absent(
  self : FlatHashMap[K, V],
  key : K,
  value : V,
) -> Bool {
  let h = hash_key(key)
  if self.cap == 0 {
    self.insert_prepared(h, 0, key, value)
    return true
  }
  let pos = self.find_or_prepare_insert(key, h)
  guard pos < 0 else { false }
  self.insert_prepared(h, -(pos + 1), key, value)
  true
}

///|
/// Returns the existing value for `key`, or computes and inserts `init()` if
/// absent.
pub fn[K : Hash + Eq, V] FlatHashMap::get_or_init(
  self : FlatHashMap[K, V],
  key : K,
  init : () -> V raise?,
) -> V raise? {
  let h = hash_key(key)
  if self.cap == 0 {
    let val = init()
    self.insert_prepared(h, 0, key, val)
    return val
  }
  let pos = self.find_or_prepare_insert(key, h)
  if pos >= 0 {
    return self.vals_buf[pos]
  }
  let val = init()
  self.insert_prepared(h, -(pos + 1), key, val)
  val
}

///|
/// Atomically inspects, inserts, updates, or deletes `key` in a single hash
/// probe (inspired by OCaml Jane Street `Core` `Map.change`).
///
/// Calls `f(current_value)` once:
/// - `Some(v)` stores `v` (inserting if absent or updating in place if present).
/// - `None` removes the entry if present, or performs a no-op if absent.
///
/// # Example
/// ```mbt check
/// test {
///   let counts = @flat_map.FlatHashMap([("a", 1)])
///   counts.change("a", prev => Some(prev.unwrap_or(0) + 1))
///   counts.change("b", prev => Some(prev.unwrap_or(0) + 1))
///   counts.change("a", _ => None)
///   debug_inspect(counts.get("a"), content="None")
///   debug_inspect(counts.get("b"), content="Some(1)")
/// }
/// ```
pub fn[K : Hash + Eq, V] FlatHashMap::change(
  self : FlatHashMap[K, V],
  key : K,
  f : (V?) -> V? raise?,
) -> Unit raise? {
  let h = hash_key(key)
  if self.cap == 0 {
    if f(None) is Some(val) {
      self.insert_prepared(h, 0, key, val)
    }
    return
  }
  let pos = self.find_or_prepare_insert(key, h)
  if pos >= 0 {
    match f(Some(self.vals_buf[pos])) {
      Some(val) => self.vals_buf[pos] = val
      None => self.erase_slot(pos)
    }
  } else if f(None) is Some(val) {
    self.insert_prepared(h, -(pos + 1), key, val)
  }
}

///|
/// Inserts or updates `key` in a single hash probe using `f(current_value)`
/// (inspired by OCaml Jane Street `Core` `Map.update`).
pub fn[K : Hash + Eq, V] FlatHashMap::update(
  self : FlatHashMap[K, V],
  key : K,
  f : (V?) -> V raise?,
) -> Unit raise? {
  self.change(key, prev => Some(f(prev)))
}

///|
/// Removes `key` from the map in expected `O(1)` time and returns its value, or
/// `None` if absent.
pub fn[K : Hash + Eq, V] FlatHashMap::remove(
  self : FlatHashMap[K, V],
  key : K,
) -> V? {
  guard self.len > 0 else { None }
  let idx = self.find_slot(key, hash_key(key))
  guard idx >= 0 else { None }
  let prev = self.vals_buf[idx]
  self.erase_slot(idx)
  Some(prev)
}

///|
/// Removes all entries in `O(capacity)` time while retaining allocated buckets.
pub fn[K, V] FlatHashMap::clear(self : FlatHashMap[K, V]) -> Unit {
  guard self.cap > 0 else { () }
  self.ctrl.fill(CTRL_EMPTY)
  self.keys_buf = UninitializedArray::make(self.cap)
  self.vals_buf = UninitializedArray::make(self.cap)
  self.len = 0
  self.growth_left = max_load_for(self.cap)
}

///|
/// Removes every entry for which `pred(key, value)` returns `true` and appends
/// the removed `(key, value)` pairs to `dst` in a single table scan (combining
/// Rust `extract_if` with Go-style caller-buffer reuse).
pub fn[K, V] FlatHashMap::extract_if(
  self : FlatHashMap[K, V],
  pred : (K, V) -> Bool raise?,
  dst : Array[(K, V)],
) -> Unit raise? {
  for i in 0..<self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = self.keys_buf[i]
      let v = self.vals_buf[i]
      if pred(k, v) {
        dst.push((k, v))
        self.erase_slot(i)
      }
    }
  }
}

///|
/// Retains only entries for which `pred(key, value)` returns `true`.
pub fn[K, V] FlatHashMap::retain(
  self : FlatHashMap[K, V],
  pred : (K, V) -> Bool raise?,
) -> Unit raise? {
  for i in 0..<self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = self.keys_buf[i]
      let v = self.vals_buf[i]
      if !pred(k, v) {
        self.erase_slot(i)
      }
    }
  }
}

///|
/// Iterates over all `(key, value)` pairs in bucket order.
pub fn[K, V] FlatHashMap::iter(self : FlatHashMap[K, V]) -> Iter[(K, V)] {
  let mut i = 0
  Iter(
    fn() {
      while i < self.cap {
        let cur = i
        i += 1
        if (self.ctrl.unsafe_get(cur).to_int() & 0x80) == 0 {
          return Some((self.keys_buf[cur], self.vals_buf[cur]))
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
/// Iterates over all `(key, value)` pairs as a two-element iterator in bucket
/// order.
pub fn[K, V] FlatHashMap::iter2(self : FlatHashMap[K, V]) -> Iter2[K, V] {
  Iter2(self.iter())
}

///|
/// Iterates over all keys in bucket order.
pub fn[K, V] FlatHashMap::keys(self : FlatHashMap[K, V]) -> Iter[K] {
  let mut i = 0
  Iter(
    fn() {
      while i < self.cap {
        let cur = i
        i += 1
        if (self.ctrl.unsafe_get(cur).to_int() & 0x80) == 0 {
          return Some(self.keys_buf[cur])
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
/// Iterates over all values in bucket order.
pub fn[K, V] FlatHashMap::values(self : FlatHashMap[K, V]) -> Iter[V] {
  let mut i = 0
  Iter(
    fn() {
      while i < self.cap {
        let cur = i
        i += 1
        if (self.ctrl.unsafe_get(cur).to_int() & 0x80) == 0 {
          return Some(self.vals_buf[cur])
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
/// Appends all `(key, value)` pairs into `dst` without allocating an
/// intermediate array (Go-style caller-buffer reuse).
pub fn[K, V] FlatHashMap::append_to(
  self : FlatHashMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  let ctrl = self.ctrl
  let keys = self.keys_buf
  let vals = self.vals_buf
  for i in 0..<self.cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      dst.push((keys[i], vals[i]))
    }
  }
}

///|
/// Collects all `(key, value)` pairs into a newly allocated `Array`.
pub fn[K, V] FlatHashMap::to_array(self : FlatHashMap[K, V]) -> Array[(K, V)] {
  let out : Array[(K, V)] = Array(capacity=self.len)
  self.append_to(out)
  out
}

///|
pub impl[K, V] Default for FlatHashMap[K, V] with fn default() {
  FlatHashMap::empty()
}

///|
pub impl[K : Hash + Eq, V : Eq] Eq for FlatHashMap[K, V] with fn equal(
  self,
  other,
) {
  guard self.len == other.len else { false }
  for k, v in self.iter2() {
    guard other.get(k) == Some(v) else { return false }
  }
  true
}

///|
pub impl[K : @debug.Debug, V : @debug.Debug] @debug.Debug for FlatHashMap[K, V] with fn to_repr(
  self,
) {
  @debug.Repr::opaque_(
    "FlatHashMap",
    @debug.Repr::map([ for k, v in self.iter2() => (Repr(k), Repr(v)) ]),
  )
}
