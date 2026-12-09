// SAFETY NOTE
// `BytesInterner` pairs dense contiguous storage (`items : Array[Bytes]`,
// `hashes : Array[UInt32]`, both of length `len`) with an append-only
// SwissTable sparse index (`ctrl`, `indices`, `bucket_cap`, `mask`).
// - `items.length() == hashes.length()` at every public boundary;
// - Every live sparse bucket `b` with `ctrl[b] != CTRL_EMPTY` holds a dense
//   index `0 <= indices[b] < items.length()`;
// - `intern(view : BytesView)` allocates zero `Bytes` objects on a hit,
//   converting `view.to_bytes()` only when inserting a new unique byte slice.

///|
/// Fast, zero-BigInt, full-avalanche 32-bit hash of a `BytesView` directly
/// over its backing byte buffer (4 bytes / 32 bits per step + Murmur3 `fmix32`
/// finalizer).
///
/// Produces bit-exact identical hashes across `wasm`, `wasm-gc`, `js`, and
/// `native` with zero allocations.
fn hash_bytes_view32(v : BytesView) -> UInt32 {
  let buf = v.data()
  let start = v.start_offset()
  let len = v.length()
  let end = start + len
  let mut h : Int32 = len ^ -1640531535 // 0x9E3779B1
  let mut i = start
  let limit = end - 3
  while i < limit {
    let w = buf.unsafe_get(i).to_int() |
      (buf.unsafe_get(i + 1).to_int() << 8) |
      (buf.unsafe_get(i + 2).to_int() << 16) |
      (buf.unsafe_get(i + 3).to_int() << 24)
    h = (h ^ w) * -2048144777 // 0x85EBCA77
    let hu = h.reinterpret_as_uint()
    h = ((hu << 13) | (hu >> 19)).reinterpret_as_int()
    i += 4
  }
  if i < end {
    let mut tail = 0
    let mut shift = 0
    while i < end {
      tail = tail | (buf.unsafe_get(i).to_int() << shift)
      shift += 8
      i += 1
    }
    h = (h ^ tail) * -2048144777
  }
  let u1 = h.reinterpret_as_uint()
  let h1 = ((u1 ^ (u1 >> 16)).reinterpret_as_int() * -2048144789).reinterpret_as_uint()
  let h2 = ((h1 ^ (h1 >> 13)).reinterpret_as_int() * -1028477387).reinterpret_as_uint()
  h2 ^ (h2 >> 16)
}

///|
/// A zero-allocation-on-hit byte-slice interning pool mapping unique byte
/// sequences to compact 32-bit `#valtype Symbol` handles.
///
/// Mirrors `StringInterner` for binary protocols, wire-format tokens, and
/// columnar dictionary encoding:
/// - **`BytesView` hit zero allocation**: `intern(view)` and `get(view)` hash
///   (4 bytes per step, zero `BigInt`) and compare directly over the view's
///   backing bytes without allocating a `Bytes` copy unless newly inserted;
/// - **Append-only SwissTable (`7/8` load, zero tombstones)**: 1-load home-slot
///   fast path for both hits and empty misses, `V128` 16-way SIMD probing on
///   `wasm` / `native`, and H2-tagged scalar probing on `wasm-gc` / `js`;
/// - **`O(1)` symbol resolution**: `resolve(sym)` indexes directly into the
///   contiguous `items` buffer.
///
/// # Example
/// ```mbt check
/// test {
///   let pool = @intern.BytesInterner([])
///   let frame = b"GET /index HTTP/1.1"
///   let s1 = pool.intern(frame[0:3])
///   let s2 = pool.intern(b"GET")
///   assert_eq(s1, s2)
///   assert_eq(pool.resolve(s1), Some(b"GET"))
///   assert_eq(pool.length(), 1)
/// }
/// ```
pub struct BytesInterner {
  priv mut ctrl : FixedArray[Byte]
  priv mut indices : FixedArray[Int32]
  priv mut bucket_cap : Int32
  priv mut mask : Int32
  priv mut max_load : Int32
  priv items : Array[Bytes]
  priv hashes : Array[UInt32]
}

///|
fn BytesInterner::empty(capacity~ : Int32 = 0) -> BytesInterner {
  let clamped = intern_clamp_entries(capacity)
  let bcap = intern_next_pow2_cap(clamped)
  if bcap == 0 {
    {
      ctrl: FixedArray::make(0, CTRL_EMPTY),
      indices: FixedArray::make(0, 0),
      bucket_cap: 0,
      mask: 0,
      max_load: 0,
      items: [],
      hashes: [],
    }
  } else {
    {
      ctrl: FixedArray::make(bcap + GROUP_WIDTH, CTRL_EMPTY),
      indices: FixedArray::make(bcap, 0),
      bucket_cap: bcap,
      mask: bcap - 1,
      max_load: intern_max_load(bcap),
      items: Array(capacity=clamped),
      hashes: Array(capacity=clamped),
    }
  }
}

///|
/// Builds a `BytesInterner` populated with `values` in order, optionally
/// preallocating sparse and dense storage for at least `capacity` unique byte
/// sequences.
#alias(from_array)
pub fn BytesInterner::BytesInterner(
  values : ArrayView[BytesView],
  capacity~ : Int32 = 0,
) -> BytesInterner {
  let init_cap = if capacity > values.length() {
    capacity
  } else {
    values.length()
  }
  let pool = BytesInterner::empty(capacity=init_cap)
  for v in values {
    ignore(pool.intern(v))
  }
  pool
}

///|
/// Builds a `BytesInterner` populated from `iter`.
pub fn BytesInterner::from_iter(iter : Iter[BytesView]) -> BytesInterner {
  let pool = BytesInterner::empty()
  for v in iter {
    ignore(pool.intern(v))
  }
  pool
}

///|
#inline(never)
fn BytesInterner::rehash(self : BytesInterner, new_bcap : Int32) -> Unit {
  self.ctrl = FixedArray::make(new_bcap + GROUP_WIDTH, CTRL_EMPTY)
  self.indices = FixedArray::make(new_bcap, 0)
  self.bucket_cap = new_bcap
  self.mask = new_bcap - 1
  self.max_load = intern_max_load(new_bcap)
  let hashes = self.hashes
  let indices = self.indices
  let len = hashes.length()
  for i in 0..<len {
    let h = hashes.unsafe_get(i)
    let b = self.find_empty_bucket(h)
    self.set_ctrl(b, h2_tag(h))
    indices.unsafe_set(b, i)
  }
}

///|
#inline
fn BytesInterner::ensure_capacity_for_one(self : BytesInterner) -> Unit {
  let next_len = self.items.length() + 1
  if next_len > self.max_load {
    self.rehash(intern_next_bucket_cap(self.bucket_cap))
  }
}

///|
/// Interns a `BytesView`, returning its canonical `#valtype Symbol`.
///
/// Performs **zero heap allocations** when `b` is already present in the pool;
/// allocates `b.to_owned()` only on first insertion.
pub fn BytesInterner::intern(self : BytesInterner, b : BytesView) -> Symbol {
  let h = hash_bytes_view32(b)
  if self.bucket_cap > 0 {
    let res = self.find_or_prepare_insert(b, h)
    if res >= 0 {
      return symbol_from_index(res)
    }
    let idx = self.items.length()
    if idx + 1 <= self.max_load {
      let bucket = -(res + 1)
      self.items.push(b.to_owned())
      self.hashes.push(h)
      self.set_ctrl(bucket, h2_tag(h))
      self.indices.unsafe_set(bucket, idx)
      return symbol_from_index(idx)
    }
  }
  self.ensure_capacity_for_one()
  let idx = self.items.length()
  let bucket = self.find_empty_bucket(h)
  self.items.push(b.to_owned())
  self.hashes.push(h)
  self.set_ctrl(bucket, h2_tag(h))
  self.indices.unsafe_set(bucket, idx)
  symbol_from_index(idx)
}

///|
/// Interns an already-owned `Bytes` value without copying it on insertion.
#owned(b)
pub fn BytesInterner::intern_bytes(self : BytesInterner, b : Bytes) -> Symbol {
  let view : BytesView = b
  let h = hash_bytes_view32(view)
  if self.bucket_cap > 0 {
    let res = self.find_or_prepare_insert(view, h)
    if res >= 0 {
      return symbol_from_index(res)
    }
    let idx = self.items.length()
    if idx + 1 <= self.max_load {
      let bucket = -(res + 1)
      self.items.push(b)
      self.hashes.push(h)
      self.set_ctrl(bucket, h2_tag(h))
      self.indices.unsafe_set(bucket, idx)
      return symbol_from_index(idx)
    }
  }
  self.ensure_capacity_for_one()
  let idx = self.items.length()
  let bucket = self.find_empty_bucket(h)
  self.items.push(b)
  self.hashes.push(h)
  self.set_ctrl(bucket, h2_tag(h))
  self.indices.unsafe_set(bucket, idx)
  symbol_from_index(idx)
}

///|
/// Looks up `b` without inserting or allocating, returning its `Symbol` if
/// present.
pub fn BytesInterner::get(self : BytesInterner, b : BytesView) -> Symbol? {
  guard self.items.length() > 0 else { return None }
  let h = hash_bytes_view32(b)
  let di = self.find_dense_idx(b, h)
  if di >= 0 {
    Some(symbol_from_index(di))
  } else {
    None
  }
}

///|
/// Returns `true` if `b` is currently interned in `self` without allocating.
pub fn BytesInterner::contains(self : BytesInterner, b : BytesView) -> Bool {
  guard self.items.length() > 0 else { return false }
  let h = hash_bytes_view32(b)
  self.find_dense_idx(b, h) >= 0
}

///|
/// Resolves `sym` back to its interned `Bytes` in `O(1)` time, returning
/// `None` if `sym` is null or out of range for `self`.
pub fn BytesInterner::resolve(self : BytesInterner, sym : Symbol) -> Bytes? {
  let idx = sym.index()
  guard idx >= 0 && idx < self.items.length() else { None }
  Some(self.items.unsafe_get(idx))
}

///|
/// Returns `true` if `sym` refers to a valid interned entry in `self`.
pub fn BytesInterner::contains_symbol(
  self : BytesInterner,
  sym : Symbol,
) -> Bool {
  let idx = sym.index()
  idx >= 0 && idx < self.items.length()
}

///|
/// Returns the number of unique interned byte sequences.
#inline
pub fn BytesInterner::length(self : BytesInterner) -> Int32 {
  self.items.length()
}

///|
/// Returns `true` when zero byte sequences are interned.
#inline
pub fn BytesInterner::is_empty(self : BytesInterner) -> Bool {
  self.items.length() == 0
}

///|
/// Returns the number of unique byte sequences the current sparse index can
/// hold without rehashing (`7/8` of the backing bucket count).
#inline
pub fn BytesInterner::capacity(self : BytesInterner) -> Int32 {
  self.max_load
}

///|
/// Reserves space for at least `additional` more unique byte sequences without
/// rehashing.
pub fn BytesInterner::reserve(self : BytesInterner, additional : Int32) -> Unit {
  guard additional > 0 else { return }
  let clamped = intern_reserve_target(self.items.length(), additional)
  if clamped > self.max_load {
    let new_bcap = intern_next_pow2_cap(clamped)
    self.rehash(new_bcap)
    self.items.reserve_capacity(clamped)
    self.hashes.reserve_capacity(clamped)
  }
}

///|
/// Removes all interned byte sequences while preserving allocated buffers.
pub fn BytesInterner::clear(self : BytesInterner) -> Unit {
  self.items.clear()
  self.hashes.clear()
  if self.bucket_cap > 0 {
    self.ctrl.fill(CTRL_EMPTY)
  }
}

///|
/// Visits each `(Symbol, Bytes)` pair in insertion order.
#locals(f)
pub fn BytesInterner::each(
  self : BytesInterner,
  f : (Symbol, Bytes) -> Unit raise?,
) -> Unit raise? {
  let items = self.items
  let len = items.length()
  for i in 0..<len {
    f(symbol_from_index(i), items.unsafe_get(i))
  }
}

///|
/// Iterates over `(Symbol, Bytes)` pairs in insertion order.
pub fn BytesInterner::iter(self : BytesInterner) -> Iter[(Symbol, Bytes)] {
  let mut i = 0
  Iter(
    fn() {
      guard i < self.items.length() else { None }
      let pair = (symbol_from_index(i), self.items.unsafe_get(i))
      i += 1
      Some(pair)
    },
    size_hint=self.items.length(),
  )
}

///|
/// Iterates over `(Symbol, Bytes)` pairs using `Iter2` in insertion order.
pub fn BytesInterner::iter2(self : BytesInterner) -> Iter2[Symbol, Bytes] {
  Iter2(self.iter())
}

///|
/// Iterates over interned `Symbol` handles in insertion order.
pub fn BytesInterner::symbols(self : BytesInterner) -> Iter[Symbol] {
  let mut i = 0
  Iter(
    fn() {
      guard i < self.items.length() else { None }
      let sym = symbol_from_index(i)
      i += 1
      Some(sym)
    },
    size_hint=self.items.length(),
  )
}

///|
/// Iterates over interned `Bytes` values in insertion order.
pub fn BytesInterner::bytes(self : BytesInterner) -> Iter[Bytes] {
  let mut i = 0
  Iter(
    fn() {
      guard i < self.items.length() else { None }
      let v = self.items.unsafe_get(i)
      i += 1
      Some(v)
    },
    size_hint=self.items.length(),
  )
}

///|
/// Appends all `(Symbol, Bytes)` pairs in insertion order into `dst`.
pub fn BytesInterner::append_to(
  self : BytesInterner,
  dst : Array[(Symbol, Bytes)],
) -> Unit {
  let items = self.items
  let len = items.length()
  guard len > 0 else { return }
  dst.reserve_capacity(dst.length() + len)
  for i in 0..<len {
    dst.push((symbol_from_index(i), items.unsafe_get(i)))
  }
}

///|
/// Returns all `(Symbol, Bytes)` pairs in insertion order as a fresh array.
pub fn BytesInterner::to_array(self : BytesInterner) -> Array[(Symbol, Bytes)] {
  let out : Array[(Symbol, Bytes)] = Array(capacity=self.items.length())
  self.append_to(out)
  out
}

///|
pub impl Default for BytesInterner with fn default() {
  BytesInterner::empty()
}

///|
/// Structural equality: two interners are equal iff they contain the same
/// sequence of byte arrays assigned to the same `Symbol` handles.
pub impl Eq for BytesInterner with fn equal(self, other) {
  let len = self.items.length()
  guard len == other.items.length() else { false }
  let a = self.items
  let b = other.items
  for i in 0..<len {
    if a.unsafe_get(i) != b.unsafe_get(i) {
      return false
    }
  }
  true
}

///|
pub impl @debug.Debug for BytesInterner with fn to_repr(self) {
  @debug.Repr::opaque_("BytesInterner", Repr(self.items))
}
