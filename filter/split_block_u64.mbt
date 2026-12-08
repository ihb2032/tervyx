// Native / Wasm / Wasm-GC 64-bit integer hashing bridge for `SplitBlockBloom`.

///|
/// Inserts a 32-bit signed integer hashed with 64-bit `@hash.hash_int`.
pub fn SplitBlockBloom::insert_int(
  self : SplitBlockBloom,
  value : Int32,
) -> Unit {
  self.insert_hash(@hash.hash_int(value))
}

///|
/// Tests membership of a 32-bit signed integer hashed with 64-bit
/// `@hash.hash_int`.
pub fn SplitBlockBloom::contains_int(
  self : SplitBlockBloom,
  value : Int32,
) -> Bool {
  self.contains_hash(@hash.hash_int(value))
}

///|
/// Inserts any `Hash` key by widening its 32-bit hash through
/// `@hash.hash_int`.
pub fn[T : Hash] SplitBlockBloom::insert(
  self : SplitBlockBloom,
  value : T,
) -> Unit {
  self.insert_hash(@hash.hash_int(value.hash()))
}

///|
/// Tests membership of any `Hash` key by widening its 32-bit hash through
/// `@hash.hash_int`.
pub fn[T : Hash] SplitBlockBloom::contains(
  self : SplitBlockBloom,
  value : T,
) -> Bool {
  self.contains_hash(@hash.hash_int(value.hash()))
}
