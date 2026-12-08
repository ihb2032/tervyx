// Native / Wasm / Wasm-GC 64-bit fast-range and integer lookup paths for
// `BinaryFuse8` and `BinaryFuse16`.

///|
#inline
fn bfuse_fastrange32(h_hi : UInt32, limit : Int32) -> Int32 {
  ((h_hi.to_uint64() * limit.to_uint64()) >> 32).to_int()
}

///|
/// Tests membership of a 32-bit signed integer hashed with `@hash.hash_int`.
pub fn BinaryFuse8::contains_int(self : BinaryFuse8, value : Int32) -> Bool {
  self.contains_hash(@hash.hash_int(value))
}

///|
/// Tests membership of any `Hash` key by widening its 32-bit hash through
/// `@hash.hash_int`.
pub fn[T : Hash] BinaryFuse8::contains(self : BinaryFuse8, value : T) -> Bool {
  self.contains_hash(@hash.hash_int(value.hash()))
}

///|
/// Tests membership of a 32-bit signed integer hashed with `@hash.hash_int`.
pub fn BinaryFuse16::contains_int(self : BinaryFuse16, value : Int32) -> Bool {
  self.contains_hash(@hash.hash_int(value))
}

///|
/// Tests membership of any `Hash` key by widening its 32-bit hash through
/// `@hash.hash_int`.
pub fn[T : Hash] BinaryFuse16::contains(self : BinaryFuse16, value : T) -> Bool {
  self.contains_hash(@hash.hash_int(value.hash()))
}
