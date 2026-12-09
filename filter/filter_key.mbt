// Unified key-hashing trait for `SplitBlockBloom`, `BinaryFuse8`, and
// `BinaryFuse16`.
//
// Built-in implementations hash `Bytes`/`BytesView` via 64-bit XXH64
// (`@hash.hash_bytes`), `String`/`StringView` via `@hash.hash_string`, and
// `Int32`/`Int64`/`UInt64` via Stafford Mix13 (`@hash.hash_int` /
// `@hash.hash_int64` / `@hash.hash_uint64`). On `js`, `Int32` overrides the
// filter-level default methods to run bit-exact 32-bit `(lo, hi)` Stafford
// Mix13 with zero `BigInt` allocations.

///|
/// Key hashing contract for probabilistic filters (`SplitBlockBloom`,
/// `BinaryFuse8`, `BinaryFuse16`).
///
/// Downstream types only need to implement `filter_hash`; the filter-level
/// dispatch methods have default implementations forwarding to `*_hash`.
pub(open) trait FilterKey {
  fn filter_hash(Self) -> UInt64
  fn insert_into_bloom(Self, SplitBlockBloom) -> Unit = _
  fn contains_in_bloom(Self, SplitBlockBloom) -> Bool = _
  fn contains_in_fuse8(Self, BinaryFuse8) -> Bool = _
  fn contains_in_fuse16(Self, BinaryFuse16) -> Bool = _
}

///|
impl FilterKey with fn insert_into_bloom(self, bloom) {
  bloom.insert_hash(self.filter_hash())
}

///|
impl FilterKey with fn contains_in_bloom(self, bloom) {
  bloom.contains_hash(self.filter_hash())
}

///|
impl FilterKey with fn contains_in_fuse8(self, fuse) {
  fuse.contains_hash(self.filter_hash())
}

///|
impl FilterKey with fn contains_in_fuse16(self, fuse) {
  fuse.contains_hash(self.filter_hash())
}

///|
pub impl FilterKey for Int64 with fn filter_hash(self) {
  @hash.hash_int64(self)
}

///|
pub impl FilterKey for UInt64 with fn filter_hash(self) {
  @hash.hash_uint64(self)
}

///|
pub impl FilterKey for BytesView with fn filter_hash(self) {
  @hash.hash_bytes(self)
}

///|
pub impl FilterKey for Bytes with fn filter_hash(self) {
  @hash.hash_bytes(self)
}

///|
pub impl FilterKey for StringView with fn filter_hash(self) {
  @hash.hash_string(self)
}

///|
pub impl FilterKey for String with fn filter_hash(self) {
  @hash.hash_string(self)
}
