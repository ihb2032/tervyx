// Native / Wasm / Wasm-GC 64-bit fast-range and `Int32` `FilterKey`
// implementation shared by `SplitBlockBloom`, `BinaryFuse8`, and
// `BinaryFuse16`.

///|
pub impl FilterKey for Int32 with fn filter_hash(self) {
  @hash.hash_int(self)
}

///|
#inline
fn bfuse_fastrange32(h_hi : UInt32, limit : Int32) -> Int32 {
  ((h_hi.to_uint64() * limit.to_uint64()) >> 32).to_int()
}
