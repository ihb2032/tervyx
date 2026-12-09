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
#inline
fn[K : Hash] hash_key(key : K) -> UInt32 {
  // Single-multiply 32-bit Fibonacci/bijection mixer: mixes all 32 bits from
  // `key.hash()` into both H1 (low bits) and H2 (top 7 bits) natively in
  // 32-bit registers across wasm, wasm-gc, js, and native.
  let h = key.hash().reinterpret_as_uint()
  let m = (h ^ (h >> 16)) * 0x45D9F3BU
  m ^ (m >> 16)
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
  priv mut ver : Int32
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
      ver: 0,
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
      ver: 0,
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
#inline
pub fn[K, V] FlatHashMap::length(self : FlatHashMap[K, V]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the map contains no entries.
#inline
pub fn[K, V] FlatHashMap::is_empty(self : FlatHashMap[K, V]) -> Bool {
  self.len == 0
}

///|
/// Returns the number of allocated bucket slots (`0` or a power of two `>= 16`).
#inline
pub fn[K, V] FlatHashMap::capacity(self : FlatHashMap[K, V]) -> Int32 {
  self.cap
}

///|
#inline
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
#inline(never)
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
  self.ver += 1
  for i in 0..<old_cap {
    if (old_ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = old_keys[i]
      let h = hash_key(k)
      let dst = find_insert_slot_raw(self.ctrl, self.mask, h)
      self.set_ctrl(dst, h2_tag(h))
      self.keys_buf[dst] = k
      self.vals_buf[dst] = old_vals[i]
    }
  }
}

///|
#inline
fn[K : Hash, V] FlatHashMap::ensure_space_for_insert(
  self : FlatHashMap[K, V],
) -> Unit {
  if self.cap == 0 {
    self.rehash(16)
  } else if self.growth_left == 0 {
    self.rehash(swiss_next_growth_cap(self.cap, self.len))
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
  self.ver += 1
}

///|
/// Ensures the table can hold at least `additional` more entries without
/// reallocating.
pub fn[K : Hash, V] FlatHashMap::reserve(
  self : FlatHashMap[K, V],
  additional : Int32,
) -> Unit {
  guard additional > 0 else { () }
  let required = swiss_reserve_target(self.len, additional)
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
    self.ver += 1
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
    find_insert_slot_raw(self.ctrl, self.mask, h)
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
  self.ver += 1
}

///|
/// Inserts or updates `key` with `value` in amortized `O(1)` time, returning
/// the previous value if `key` was already present.
#owned(key, value)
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
/// Returns the existing value for `key`, or computes and inserts `init()` if
/// absent.
#locals(init)
pub fn[K : Hash + Eq, V] FlatHashMap::get_or_init(
  self : FlatHashMap[K, V],
  key : K,
  init : () -> V raise?,
) -> V raise? {
  let h = hash_key(key)
  let prepared = if self.cap == 0 {
    0
  } else {
    let pos = self.find_or_prepare_insert(key, h)
    if pos >= 0 {
      return self.vals_buf[pos]
    }
    -(pos + 1)
  }
  let v0 = self.ver
  let val = init()
  if self.ver == v0 {
    self.insert_prepared(h, prepared, key, val)
  } else {
    ignore(self.set(key, val))
  }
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
#locals(f)
pub fn[K : Hash + Eq, V] FlatHashMap::change(
  self : FlatHashMap[K, V],
  key : K,
  f : (V?) -> V? raise?,
) -> Unit raise? {
  let h = hash_key(key)
  let pos = if self.cap == 0 { -1 } else { self.find_or_prepare_insert(key, h) }
  let v0 = self.ver
  if pos >= 0 {
    match f(Some(self.vals_buf[pos])) {
      Some(val) =>
        if self.ver == v0 {
          self.vals_buf[pos] = val
        } else {
          ignore(self.set(key, val))
        }
      None =>
        if self.ver == v0 {
          self.erase_slot(pos)
        } else {
          ignore(self.remove(key))
        }
    }
  } else if f(None) is Some(val) {
    if self.ver == v0 {
      self.insert_prepared(h, -(pos + 1), key, val)
    } else {
      ignore(self.set(key, val))
    }
  }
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
  self.ver += 1
}

///|
/// Removes every entry for which `pred(key, value)` returns `true` and appends
/// the removed `(key, value)` pairs to `dst` in a single table scan (combining
/// Rust `extract_if` with Go-style caller-buffer reuse).
#locals(pred)
pub fn[K, V] FlatHashMap::extract_if(
  self : FlatHashMap[K, V],
  pred : (K, V) -> Bool raise?,
  dst : Array[(K, V)],
) -> Unit raise? {
  let mut i = 0
  while i < self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = self.keys_buf[i]
      let v = self.vals_buf[i]
      let v0 = self.ver
      if pred(k, v) && self.ver == v0 {
        dst.push((k, v))
        self.erase_slot(i)
      }
    }
    i += 1
  }
}

///|
/// Retains only entries for which `pred(key, value)` returns `true`.
#locals(pred)
pub fn[K, V] FlatHashMap::retain(
  self : FlatHashMap[K, V],
  pred : (K, V) -> Bool raise?,
) -> Unit raise? {
  let mut i = 0
  while i < self.cap {
    if (self.ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      let k = self.keys_buf[i]
      let v = self.vals_buf[i]
      let v0 = self.ver
      if !pred(k, v) && self.ver == v0 {
        self.erase_slot(i)
      }
    }
    i += 1
  }
}

///|
/// Visits every `(key, value)` entry in bucket order without allocating an
/// iterator.
#locals(f)
pub fn[K, V] FlatHashMap::each(
  self : FlatHashMap[K, V],
  f : (K, V) -> Unit raise?,
) -> Unit raise? {
  let ctrl = self.ctrl
  let keys = self.keys_buf
  let vals = self.vals_buf
  let cap = self.cap
  for i in 0..<cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      f(keys[i], vals[i])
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
fn[K, V] flat_hash_map_append_to(
  src : FlatHashMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  guard src.len > 0 else { return }
  dst.reserve_capacity(dst.length() + src.len)
  let ctrl = src.ctrl
  let keys = src.keys_buf
  let vals = src.vals_buf
  for i in 0..<src.cap {
    if (ctrl.unsafe_get(i).to_int() & 0x80) == 0 {
      dst.push((keys[i], vals[i]))
    }
  }
}

///|
/// Appends all `(key, value)` pairs into `dst` without allocating an
/// intermediate array (Go-style caller-buffer reuse).
pub fn[K, V] FlatHashMap::append_to(
  self : FlatHashMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  flat_hash_map_append_to(self, dst)
}

///|
/// Moves all `(key, value)` pairs into `dst` and clears the map while
/// retaining allocated buckets.
pub fn[K, V] FlatHashMap::drain_into(
  self : FlatHashMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  flat_hash_map_append_to(self, dst)
  self.clear()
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
