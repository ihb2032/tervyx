// SAFETY NOTE
// `StringInterner` pairs dense contiguous storage (`strings : Array[String]`,
// `hashes : Array[UInt32]`, both of length `len`) with an append-only
// SwissTable sparse index (`ctrl`, `indices`, `bucket_cap`, `mask`).
// - `strings.length() == hashes.length()` at every public boundary;
// - Every live sparse bucket `b` with `ctrl[b] != CTRL_EMPTY` holds a dense
//   index `0 <= indices[b] < strings.length()`;
// - `intern(view : StringView)` allocates zero `String` objects on a hit,
//   converting `view.to_string()` only when inserting a new unique string.

///|
/// Fast, zero-BigInt, full-avalanche 32-bit hash of a `StringView` directly
/// over its backing UTF-16 code units (2 code units / 32 bits per step +
/// Murmur3 `fmix32` finalizer).
///
/// Produces bit-exact identical hashes across `wasm`, `wasm-gc`, `js`, and
/// `native` with zero allocations.
fn hash_string_view32(s : StringView) -> UInt32 {
  let raw = s.data()
  let start = s.start_offset()
  let len = s.length()
  let end = start + len
  let mut h : Int32 = len ^ -1640531535 // 0x9E3779B1
  let mut i = start
  let limit = end - 1
  while i < limit {
    let w = raw.unsafe_get(i).to_int() | (raw.unsafe_get(i + 1).to_int() << 16)
    h = (h ^ w) * -2048144777 // 0x85EBCA77
    let hu = h.reinterpret_as_uint()
    h = ((hu << 13) | (hu >> 19)).reinterpret_as_int()
    i += 2
  }
  if i < end {
    h = (h ^ raw.unsafe_get(i).to_int()) * -2048144777
  }
  // Murmur3 fmix32 finalizer for full H1/H2 bit avalanche
  let u1 = h.reinterpret_as_uint()
  let h1 = ((u1 ^ (u1 >> 16)).reinterpret_as_int() * -2048144789).reinterpret_as_uint() // 0x85EBCA6B
  let h2 = ((h1 ^ (h1 >> 13)).reinterpret_as_int() * -1028477387).reinterpret_as_uint() // 0xC2B2AE35
  h2 ^ (h2 >> 16)
}

///|
/// A zero-allocation-on-hit string interning pool mapping unique strings to
/// compact 32-bit `#valtype Symbol` handles.
///
/// Inspired by Rust `lasso` / `string-interner`, Go 1.23 `unique`, LLVM
/// `StringPool`, and Zig `StringInternPool`:
/// - **`StringView` hit zero allocation**: `intern(view)` and `get(view)` hash
///   and compare directly over the view's backing UTF-16 code units without
///   materializing a `String` unless the string is newly inserted;
/// - **Append-only SwissTable (`7/8` load, zero tombstones)**: 1-load home-slot
///   fast path for both hits and misses, `V128` 16-way SIMD probing on `wasm` /
///   `native`, and H2-tagged scalar probing on `wasm-gc` / `js`;
/// - **`O(1)` symbol resolution**: `resolve(sym)` indexes directly into the
///   contiguous `strings` buffer.
///
/// # Example
/// ```mbt check
/// test {
///   let pool = @intern.StringInterner([])
///   let s1 = pool.intern("hello")
///   let s2 = pool.intern("hello world"[:5])
///   assert_eq(s1, s2)
///   assert_eq(pool.resolve(s1), Some("hello"))
///   assert_eq(pool.length(), 1)
/// }
/// ```
pub struct StringInterner {
  priv mut ctrl : FixedArray[Byte]
  priv mut indices : FixedArray[Int32]
  priv mut bucket_cap : Int32
  priv mut mask : Int32
  priv mut max_load : Int32
  priv strings : Array[String]
  priv hashes : Array[UInt32]
}

///|
fn StringInterner::empty(capacity~ : Int32 = 0) -> StringInterner {
  let clamped = intern_clamp_entries(capacity)
  let bcap = intern_next_pow2_cap(clamped)
  if bcap == 0 {
    {
      ctrl: FixedArray::make(0, CTRL_EMPTY),
      indices: FixedArray::make(0, 0),
      bucket_cap: 0,
      mask: 0,
      max_load: 0,
      strings: [],
      hashes: [],
    }
  } else {
    {
      ctrl: FixedArray::make(bcap + GROUP_WIDTH, CTRL_EMPTY),
      indices: FixedArray::make(bcap, 0),
      bucket_cap: bcap,
      mask: bcap - 1,
      max_load: intern_max_load(bcap),
      strings: Array(capacity=clamped),
      hashes: Array(capacity=clamped),
    }
  }
}

///|
/// Builds a `StringInterner` populated with `values` in order, optionally
/// preallocating sparse and dense storage for at least `capacity` unique
/// strings.
#alias(from_array)
pub fn StringInterner::StringInterner(
  values : ArrayView[StringView],
  capacity~ : Int32 = 0,
) -> StringInterner {
  let init_cap = if capacity > values.length() {
    capacity
  } else {
    values.length()
  }
  let pool = StringInterner::empty(capacity=init_cap)
  for v in values {
    ignore(pool.intern(v))
  }
  pool
}

///|
/// Builds a `StringInterner` populated from `iter`.
pub fn StringInterner::from_iter(iter : Iter[StringView]) -> StringInterner {
  let pool = StringInterner::empty()
  for v in iter {
    ignore(pool.intern(v))
  }
  pool
}

///|
#inline(never)
fn StringInterner::rehash(self : StringInterner, new_bcap : Int32) -> Unit {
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
fn StringInterner::ensure_capacity_for_one(self : StringInterner) -> Unit {
  let next_len = self.strings.length() + 1
  if next_len > self.max_load {
    self.rehash(intern_next_bucket_cap(self.bucket_cap))
  }
}

///|
/// Interns a `StringView`, returning its canonical `#valtype Symbol`.
///
/// Performs **zero heap allocations** when `s` is already present in the pool;
/// allocates `s.to_owned()` only on first insertion.
pub fn StringInterner::intern(self : StringInterner, s : StringView) -> Symbol {
  let h = hash_string_view32(s)
  if self.bucket_cap > 0 {
    let res = self.find_or_prepare_insert(s, h)
    if res >= 0 {
      return symbol_from_index(res)
    }
    let idx = self.strings.length()
    if idx + 1 <= self.max_load {
      let bucket = -(res + 1)
      self.strings.push(s.to_owned())
      self.hashes.push(h)
      self.set_ctrl(bucket, h2_tag(h))
      self.indices.unsafe_set(bucket, idx)
      return symbol_from_index(idx)
    }
  }
  self.ensure_capacity_for_one()
  let idx = self.strings.length()
  let bucket = self.find_empty_bucket(h)
  self.strings.push(s.to_owned())
  self.hashes.push(h)
  self.set_ctrl(bucket, h2_tag(h))
  self.indices.unsafe_set(bucket, idx)
  symbol_from_index(idx)
}

///|
/// Interns an already-owned `String` without copying it on insertion.
#owned(s)
pub fn StringInterner::intern_string(
  self : StringInterner,
  s : String,
) -> Symbol {
  let view : StringView = s
  let h = hash_string_view32(view)
  if self.bucket_cap > 0 {
    let res = self.find_or_prepare_insert(view, h)
    if res >= 0 {
      return symbol_from_index(res)
    }
    let idx = self.strings.length()
    if idx + 1 <= self.max_load {
      let bucket = -(res + 1)
      self.strings.push(s)
      self.hashes.push(h)
      self.set_ctrl(bucket, h2_tag(h))
      self.indices.unsafe_set(bucket, idx)
      return symbol_from_index(idx)
    }
  }
  self.ensure_capacity_for_one()
  let idx = self.strings.length()
  let bucket = self.find_empty_bucket(h)
  self.strings.push(s)
  self.hashes.push(h)
  self.set_ctrl(bucket, h2_tag(h))
  self.indices.unsafe_set(bucket, idx)
  symbol_from_index(idx)
}

///|
/// Looks up `s` without inserting or allocating, returning its `Symbol` if
/// present.
pub fn StringInterner::get(self : StringInterner, s : StringView) -> Symbol? {
  guard self.strings.length() > 0 else { return None }
  let h = hash_string_view32(s)
  let di = self.find_dense_idx(s, h)
  if di >= 0 {
    Some(symbol_from_index(di))
  } else {
    None
  }
}

///|
/// Returns `true` if `s` is currently interned in `self` without allocating.
pub fn StringInterner::contains(self : StringInterner, s : StringView) -> Bool {
  guard self.strings.length() > 0 else { return false }
  let h = hash_string_view32(s)
  self.find_dense_idx(s, h) >= 0
}

///|
/// Resolves `sym` back to its interned `String` in `O(1)` time, returning
/// `None` if `sym` is null or out of range for `self`.
pub fn StringInterner::resolve(self : StringInterner, sym : Symbol) -> String? {
  let idx = sym.index()
  guard idx >= 0 && idx < self.strings.length() else { None }
  Some(self.strings.unsafe_get(idx))
}

///|
/// Returns `true` if `sym` refers to a valid interned entry in `self`.
pub fn StringInterner::contains_symbol(
  self : StringInterner,
  sym : Symbol,
) -> Bool {
  let idx = sym.index()
  idx >= 0 && idx < self.strings.length()
}

///|
/// Returns the number of unique interned strings.
#inline
pub fn StringInterner::length(self : StringInterner) -> Int32 {
  self.strings.length()
}

///|
/// Returns `true` when zero strings are interned.
#inline
pub fn StringInterner::is_empty(self : StringInterner) -> Bool {
  self.strings.length() == 0
}

///|
/// Returns the number of unique strings the current sparse index can hold
/// without rehashing (`7/8` of the backing bucket count).
#inline
pub fn StringInterner::capacity(self : StringInterner) -> Int32 {
  self.max_load
}

///|
/// Reserves space for at least `additional` more unique strings without
/// rehashing.
pub fn StringInterner::reserve(
  self : StringInterner,
  additional : Int32,
) -> Unit {
  guard additional > 0 else { return }
  let clamped = intern_reserve_target(self.strings.length(), additional)
  if clamped > self.max_load {
    let new_bcap = intern_next_pow2_cap(clamped)
    self.rehash(new_bcap)
    self.strings.reserve_capacity(clamped)
    self.hashes.reserve_capacity(clamped)
  }
}

///|
/// Removes all interned strings while preserving allocated backing buffers.
pub fn StringInterner::clear(self : StringInterner) -> Unit {
  self.strings.clear()
  self.hashes.clear()
  if self.bucket_cap > 0 {
    self.ctrl.fill(CTRL_EMPTY)
  }
}

///|
/// Visits each `(Symbol, String)` pair in insertion order.
#locals(f)
pub fn StringInterner::each(
  self : StringInterner,
  f : (Symbol, String) -> Unit raise?,
) -> Unit raise? {
  let strings = self.strings
  let len = strings.length()
  for i in 0..<len {
    f(symbol_from_index(i), strings.unsafe_get(i))
  }
}

///|
/// Iterates over `(Symbol, String)` pairs in insertion order.
pub fn StringInterner::iter(self : StringInterner) -> Iter[(Symbol, String)] {
  let mut i = 0
  Iter(
    fn() {
      guard i < self.strings.length() else { None }
      let pair = (symbol_from_index(i), self.strings.unsafe_get(i))
      i += 1
      Some(pair)
    },
    size_hint=self.strings.length(),
  )
}

///|
/// Iterates over `(Symbol, String)` pairs using `Iter2` in insertion order.
pub fn StringInterner::iter2(self : StringInterner) -> Iter2[Symbol, String] {
  Iter2(self.iter())
}

///|
/// Iterates over interned `Symbol` handles in insertion order.
pub fn StringInterner::symbols(self : StringInterner) -> Iter[Symbol] {
  let mut i = 0
  Iter(
    fn() {
      guard i < self.strings.length() else { None }
      let sym = symbol_from_index(i)
      i += 1
      Some(sym)
    },
    size_hint=self.strings.length(),
  )
}

///|
/// Iterates over interned `String` values in insertion order.
pub fn StringInterner::strings(self : StringInterner) -> Iter[String] {
  let mut i = 0
  Iter(
    fn() {
      guard i < self.strings.length() else { None }
      let s = self.strings.unsafe_get(i)
      i += 1
      Some(s)
    },
    size_hint=self.strings.length(),
  )
}

///|
/// Appends all `(Symbol, String)` pairs in insertion order into `dst`.
pub fn StringInterner::append_to(
  self : StringInterner,
  dst : Array[(Symbol, String)],
) -> Unit {
  let strings = self.strings
  let len = strings.length()
  guard len > 0 else { return }
  dst.reserve_capacity(dst.length() + len)
  for i in 0..<len {
    dst.push((symbol_from_index(i), strings.unsafe_get(i)))
  }
}

///|
/// Returns all `(Symbol, String)` pairs in insertion order as a fresh array.
pub fn StringInterner::to_array(
  self : StringInterner,
) -> Array[(Symbol, String)] {
  let out : Array[(Symbol, String)] = Array(capacity=self.strings.length())
  self.append_to(out)
  out
}

///|
pub impl Default for StringInterner with fn default() {
  StringInterner::empty()
}

///|
/// Structural equality: two interners are equal iff they contain the same
/// sequence of strings assigned to the same `Symbol` handles.
pub impl Eq for StringInterner with fn equal(self, other) {
  let len = self.strings.length()
  guard len == other.strings.length() else { false }
  let a = self.strings
  let b = other.strings
  for i in 0..<len {
    if a.unsafe_get(i) != b.unsafe_get(i) {
      return false
    }
  }
  true
}

///|
pub impl @debug.Debug for StringInterner with fn to_repr(self) {
  @debug.Repr::opaque_("StringInterner", Repr(self.strings))
}
