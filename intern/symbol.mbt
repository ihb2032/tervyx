///|
/// Unboxed 32-bit interned symbol handle for `StringInterner` (and
/// `BytesInterner`).
///
/// `Symbol::null()` encodes `0`; live interned symbols encode dense indices
/// `0, 1, 2, ...` as `index + 1`. Comparisons and hashing operate directly on
/// the unboxed 32-bit integer in `O(1)` time, matching insertion order.
///
/// # Example
/// ```mbt check
/// test {
///   let empty = @intern.Symbol::null()
///   assert_true(empty.is_null())
///   assert_eq(empty.index(), -1)
/// }
/// ```
#derive(Eq, Compare, Hash, Debug)
#valtype
pub struct Symbol {
  priv raw : Int32
}

///|
/// Maximum supported number of interned entries (`2^27 = 134,217,728`), keeping
/// `7/8`-load sparse bucket counts (`<= 2^28`) and `index + 1` free of signed
/// 32-bit overflow.
const INTERN_MAX_ENTRIES : Int32 = 134217728

///|
/// Returns the null sentinel symbol, which never resolves in any interner.
pub fn Symbol::null() -> Symbol where {
  proof_ensure: res => symbol_is_null(res),
} {
  { raw: 0, }
}

///|
/// Returns `true` if this symbol is the null sentinel.
pub fn Symbol::is_null(
  self : Symbol,
) -> Bool where {
  proof_ensure: res => res == symbol_is_null(self),
} {
  self.raw == 0
}

///|
/// Constructs a live non-null `Symbol` from a valid dense index in
/// `[0, INTERN_MAX_ENTRIES)`.
#inline
fn symbol_from_index(
  idx : Int32,
) -> Symbol where {
  proof_require: 0 <= idx && idx < INTERN_MAX_ENTRIES,
  proof_ensure: sym => symbol_from_index_ok(idx, sym),
} {
  { raw: idx + 1, }
}

///|
/// Returns the zero-based dense index of a live symbol, or `-1` for
/// `Symbol::null()`.
pub fn Symbol::index(
  self : Symbol,
) -> Int32 where {
  proof_require: self.raw >= 0,
  proof_ensure: idx => symbol_index_ok(self, idx),
} {
  if self.raw == 0 {
    -1
  } else {
    self.raw - 1
  }
}

///|
pub impl Default for Symbol with fn default() {
  Symbol::null()
}
