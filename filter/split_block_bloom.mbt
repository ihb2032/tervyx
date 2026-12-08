// Apache Parquet / Arrow / RocksDB compatible Split-Block Bloom Filter (SBBF).
//
// SAFETY NOTE
// `blocks : FixedArray[Int32]` has length `num_blocks * 8` where `num_blocks`
// is a power of two in `[1, SBBF_MAX_BLOCKS]`. `block_mask == num_blocks - 1`
// and `block_shift == 32 - log2(num_blocks)` (`0` when `num_blocks == 1`), so
// `block_idx = ((h_hi >> block_shift) & block_mask)` strictly satisfies
// `0 <= block_idx < num_blocks`, and `base = block_idx << 3` guarantees
// `base + 0 ..= base + 7` are strictly in bounds of `blocks`.
//
// Storing raw 32-bit bit patterns in `FixedArray[Int32]` avoids unsigned
// Float64 coercions (`>>> 0`) on `js` while compiling to identical 32-bit
// `i32` loads/stores/muls on `wasm`, `wasm-gc`, and `native`.

///|
// Standard Apache Parquet SBBF 8-lane odd salts (signed 32-bit two's-complement
// representation of the 8 Parquet uint32 constants).
const SALT0 : Int32 = 0x47b6137b

///|
const SALT1 : Int32 = 0x44974d91

///|
const SALT2 : Int32 = -2010862245 // 0x8824ad5b

///|
const SALT3 : Int32 = -1565054819 // 0xa2b7289d

///|
const SALT4 : Int32 = 0x705495c7

///|
const SALT5 : Int32 = 0x2df1424b

///|
const SALT6 : Int32 = -1627633337 // 0x9efc4947

///|
const SALT7 : Int32 = 0x5c6bfb31

///|
/// A cache-line-aligned 256-bit Split-Block Bloom Filter compatible with the
/// Apache Parquet / Arrow SBBF wire specification.
///
/// Each key hashes to one 256-bit block (8 contiguous 32-bit words, fitting in
/// half a 64-byte L1 cache line) and probes 8 salted bit positions inside that
/// single block:
/// - **Zero false negatives**: every inserted item is guaranteed to test
///   positive;
/// - **Single cache-line touch** per insert or lookup, with early-exit negative
///   rejection on the first zero bit;
/// - **Parquet-compatible serialization**: `to_bytes()` / `from_bytes()` encode
///   the raw little-endian 32-byte blocks with zero header overhead;
/// - **Bit-exact cross-backend parity**: identical backing bytes and membership
///   results across `wasm`, `wasm-gc`, `js`, and `native`.
///
/// # Example
/// ```mbt check
/// test {
///   let bf = @filter.SplitBlockBloom(expected_items=1000, fp_rate=0.01)
///   bf.insert_string("alpha")
///   bf.insert_bytes(b"beta")
///   bf.insert_int(42)
///   assert_true(bf.contains_string("alpha"))
///   assert_true(bf.contains_bytes(b"beta"))
///   assert_true(bf.contains_int(42))
///   assert_eq(@filter.SplitBlockBloom::from_bytes(bf.to_bytes()), Some(bf))
/// }
/// ```
pub struct SplitBlockBloom {
  priv blocks : FixedArray[Int32]
  priv block_mask : Int32
  priv block_shift : Int32
}

///|
fn sbbf_blocks_for(expected_items : Int32, fp_rate : Double) -> Int32 {
  guard expected_items > 0 else { return 1 }
  let p = if fp_rate != fp_rate || fp_rate <= 0.000001 {
    0.000001
  } else if fp_rate >= 0.5 {
    0.5
  } else {
    fp_rate
  }
  // Exact 256-bit 8-probe SBBF density with 1.08x Poisson block-variance margin:
  // lambda = -32 * ln(1 - p^(1/8)) items/block.
  let p_eighth = @math.pow(p, 0.125)
  let denom = -32.0 * @math.ln(1.0 - p_eighth)
  let raw_blocks = (expected_items.to_double() * 1.08 / denom).ceil()
  if raw_blocks >= SBBF_MAX_BLOCKS.to_double() {
    SBBF_MAX_BLOCKS
  } else {
    sbbf_num_blocks(raw_blocks.to_int())
  }
}

///|
/// Creates an empty `SplitBlockBloom` sized for `expected_items` keys at
/// target false-positive rate `fp_rate` (default `0.01`, clamped to
/// `[1e-6, 0.5]`).
pub fn SplitBlockBloom::SplitBlockBloom(
  expected_items~ : Int32,
  fp_rate~ : Double = 0.01,
) -> SplitBlockBloom {
  let num_blocks = sbbf_blocks_for(expected_items, fp_rate)
  {
    blocks: FixedArray::make(num_blocks << 3, 0),
    block_mask: num_blocks - 1,
    block_shift: sbbf_block_shift(num_blocks),
  }
}

///|
fn sbbf_clamp_blocks(num_blocks : Int32) -> Int32 {
  if num_blocks >= SBBF_MAX_BLOCKS {
    SBBF_MAX_BLOCKS
  } else {
    sbbf_num_blocks(num_blocks)
  }
}

///|
/// Creates an empty `SplitBlockBloom` with at least `num_blocks` 256-bit
/// (32-byte) blocks, rounded up to a power of two in `[1, 2^25]`.
pub fn SplitBlockBloom::from_blocks(num_blocks : Int32) -> SplitBlockBloom {
  let clamped = sbbf_clamp_blocks(num_blocks)
  {
    blocks: FixedArray::make(clamped << 3, 0),
    block_mask: clamped - 1,
    block_shift: sbbf_block_shift(clamped),
  }
}

///|
/// Deserializes a Parquet-compatible little-endian SBBF byte buffer.
///
/// Returns `None` if `bytes` is shorter than 32 bytes, is not a multiple of
/// 32 bytes, exceeds `1 GiB`, or its block count is not a power of two.
pub fn SplitBlockBloom::from_bytes(bytes : BytesView) -> SplitBlockBloom? {
  let nbytes = bytes.length()
  guard nbytes >= 32 && nbytes <= SBBF_MAX_BYTES && (nbytes & 31) == 0 else {
    return None
  }
  let num_blocks = nbytes >> 5
  guard (num_blocks & (num_blocks - 1)) == 0 else { return None }
  let words = num_blocks << 3
  let blocks = FixedArray::make(words, 0)
  for b in 0..<num_blocks {
    for lane in 0..<8 {
      let w = sbbf_word_index(b, lane, num_blocks)
      let off = w << 2
      let b0 = bytes.unsafe_get(off).to_int()
      let b1 = bytes.unsafe_get(off + 1).to_int()
      let b2 = bytes.unsafe_get(off + 2).to_int()
      let b3 = bytes.unsafe_get(off + 3).to_int()
      blocks.unsafe_set(w, b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
    }
  }
  Some({
    blocks,
    block_mask: num_blocks - 1,
    block_shift: sbbf_block_shift(num_blocks),
  })
}

///|
/// Returns the number of 256-bit (32-byte) blocks (a power of two `>= 1`).
pub fn SplitBlockBloom::num_blocks(self : SplitBlockBloom) -> Int32 {
  self.block_mask + 1
}

///|
/// Returns the exact backing filter size in bytes (`num_blocks() * 32`).
pub fn SplitBlockBloom::byte_size(self : SplitBlockBloom) -> Int32 {
  sbbf_block_bytes(self.block_mask + 1)
}

///|
/// Returns the exact backing filter size in bits (`num_blocks() * 256`).
pub fn SplitBlockBloom::bit_size(self : SplitBlockBloom) -> Int64 {
  (self.block_mask + 1).to_int64() << 8
}

///|
/// Returns `true` when zero bits are set in the filter.
pub fn SplitBlockBloom::is_empty(self : SplitBlockBloom) -> Bool {
  let blocks = self.blocks
  let n = blocks.length()
  for i in 0..<n {
    if blocks.unsafe_get(i) != 0 {
      return false
    }
  }
  true
}

///|
/// Returns the fraction of set bits in `[0.0, 1.0]`.
pub fn SplitBlockBloom::fill_ratio(self : SplitBlockBloom) -> Double {
  let blocks = self.blocks
  let n = blocks.length()
  let mut bits : Int64 = 0L
  for i in 0..<n {
    bits += blocks.unsafe_get(i).popcnt().to_int64()
  }
  bits.to_double() / self.bit_size().to_double()
}

///|
#inline
fn SplitBlockBloom::block_base(self : SplitBlockBloom, h_hi : UInt32) -> Int32 {
  let block_idx = (h_hi >> self.block_shift).reinterpret_as_int() &
    self.block_mask
  block_idx << 3
}

///|
#inline
fn lane_mask(key : Int32, salt : Int32) -> Int32 {
  let prod = key * salt
  1 << (prod.reinterpret_as_uint() >> 27).reinterpret_as_int()
}

///|
/// Inserts a 64-bit hash `h` using split 32-bit halves (`h_hi` selects the
/// block, `h_lo` drives the 8 salted masks).
#inline
fn SplitBlockBloom::insert_pair(
  self : SplitBlockBloom,
  h_hi : UInt32,
  h_lo : Int32,
) -> Unit {
  let blocks = self.blocks
  let base = self.block_base(h_hi)
  blocks.unsafe_set(base, blocks.unsafe_get(base) | lane_mask(h_lo, SALT0))
  blocks.unsafe_set(
    base + 1,
    blocks.unsafe_get(base + 1) | lane_mask(h_lo, SALT1),
  )
  blocks.unsafe_set(
    base + 2,
    blocks.unsafe_get(base + 2) | lane_mask(h_lo, SALT2),
  )
  blocks.unsafe_set(
    base + 3,
    blocks.unsafe_get(base + 3) | lane_mask(h_lo, SALT3),
  )
  blocks.unsafe_set(
    base + 4,
    blocks.unsafe_get(base + 4) | lane_mask(h_lo, SALT4),
  )
  blocks.unsafe_set(
    base + 5,
    blocks.unsafe_get(base + 5) | lane_mask(h_lo, SALT5),
  )
  blocks.unsafe_set(
    base + 6,
    blocks.unsafe_get(base + 6) | lane_mask(h_lo, SALT6),
  )
  blocks.unsafe_set(
    base + 7,
    blocks.unsafe_get(base + 7) | lane_mask(h_lo, SALT7),
  )
}

///|
/// Probes a 64-bit hash using split 32-bit halves with fast lane-by-lane
/// negative short-circuiting inside the single 256-bit block.
#inline
fn SplitBlockBloom::contains_pair(
  self : SplitBlockBloom,
  h_hi : UInt32,
  h_lo : Int32,
) -> Bool {
  let blocks = self.blocks
  let base = self.block_base(h_hi)
  if (blocks.unsafe_get(base) & lane_mask(h_lo, SALT0)) == 0 {
    return false
  }
  if (blocks.unsafe_get(base + 1) & lane_mask(h_lo, SALT1)) == 0 {
    return false
  }
  if (blocks.unsafe_get(base + 2) & lane_mask(h_lo, SALT2)) == 0 {
    return false
  }
  if (blocks.unsafe_get(base + 3) & lane_mask(h_lo, SALT3)) == 0 {
    return false
  }
  if (blocks.unsafe_get(base + 4) & lane_mask(h_lo, SALT4)) == 0 {
    return false
  }
  if (blocks.unsafe_get(base + 5) & lane_mask(h_lo, SALT5)) == 0 {
    return false
  }
  if (blocks.unsafe_get(base + 6) & lane_mask(h_lo, SALT6)) == 0 {
    return false
  }
  (blocks.unsafe_get(base + 7) & lane_mask(h_lo, SALT7)) != 0
}

///|
/// Inserts a precomputed 64-bit hash value (`h` should be well-mixed, e.g.
/// XXH64 from `ihb2032/tervyx/hash`).
pub fn SplitBlockBloom::insert_hash(
  self : SplitBlockBloom,
  hash : UInt64,
) -> Unit {
  let h_hi = (hash >> 32).to_uint()
  let h_lo = hash.to_int()
  self.insert_pair(h_hi, h_lo)
}

///|
/// Returns `true` if `hash` may be present, or `false` if it is definitely
/// absent.
pub fn SplitBlockBloom::contains_hash(
  self : SplitBlockBloom,
  hash : UInt64,
) -> Bool {
  let h_hi = (hash >> 32).to_uint()
  let h_lo = hash.to_int()
  self.contains_pair(h_hi, h_lo)
}

///|
/// Inserts a byte slice hashed with 64-bit XXH64 (`@hash.hash_bytes`).
pub fn SplitBlockBloom::insert_bytes(
  self : SplitBlockBloom,
  data : BytesView,
) -> Unit {
  self.insert_hash(@hash.hash_bytes(data))
}

///|
/// Tests membership of a byte slice hashed with 64-bit XXH64.
pub fn SplitBlockBloom::contains_bytes(
  self : SplitBlockBloom,
  data : BytesView,
) -> Bool {
  self.contains_hash(@hash.hash_bytes(data))
}

///|
/// Inserts a string slice hashed with 64-bit XXH64 (`@hash.hash_string`).
pub fn SplitBlockBloom::insert_string(
  self : SplitBlockBloom,
  data : StringView,
) -> Unit {
  self.insert_hash(@hash.hash_string(data))
}

///|
/// Tests membership of a string slice hashed with 64-bit XXH64.
pub fn SplitBlockBloom::contains_string(
  self : SplitBlockBloom,
  data : StringView,
) -> Bool {
  self.contains_hash(@hash.hash_string(data))
}

///|
/// Inserts a 64-bit signed integer hashed with 64-bit XXH64
/// (`@hash.hash_int64`).
pub fn SplitBlockBloom::insert_int64(
  self : SplitBlockBloom,
  value : Int64,
) -> Unit {
  self.insert_hash(@hash.hash_int64(value))
}

///|
/// Tests membership of a 64-bit signed integer hashed with 64-bit XXH64.
pub fn SplitBlockBloom::contains_int64(
  self : SplitBlockBloom,
  value : Int64,
) -> Bool {
  self.contains_hash(@hash.hash_int64(value))
}

///|
/// Inserts a 64-bit unsigned integer hashed with 64-bit XXH64
/// (`@hash.hash_uint64`).
pub fn SplitBlockBloom::insert_uint64(
  self : SplitBlockBloom,
  value : UInt64,
) -> Unit {
  self.insert_hash(@hash.hash_uint64(value))
}

///|
/// Tests membership of a 64-bit unsigned integer hashed with 64-bit XXH64.
pub fn SplitBlockBloom::contains_uint64(
  self : SplitBlockBloom,
  value : UInt64,
) -> Bool {
  self.contains_hash(@hash.hash_uint64(value))
}

///|
/// Computes the bitwise union (`self |= other`) in place.
///
/// Returns `true` when `self.num_blocks() == other.num_blocks()`, or `false`
/// without mutating `self` when block counts differ.
pub fn SplitBlockBloom::union_with(
  self : SplitBlockBloom,
  other : SplitBlockBloom,
) -> Bool {
  guard self.block_mask == other.block_mask else { return false }
  let dst = self.blocks
  let src = other.blocks
  let n = dst.length()
  let mut i = 0
  while i < n {
    dst.unsafe_set(i, dst.unsafe_get(i) | src.unsafe_get(i))
    dst.unsafe_set(i + 1, dst.unsafe_get(i + 1) | src.unsafe_get(i + 1))
    dst.unsafe_set(i + 2, dst.unsafe_get(i + 2) | src.unsafe_get(i + 2))
    dst.unsafe_set(i + 3, dst.unsafe_get(i + 3) | src.unsafe_get(i + 3))
    dst.unsafe_set(i + 4, dst.unsafe_get(i + 4) | src.unsafe_get(i + 4))
    dst.unsafe_set(i + 5, dst.unsafe_get(i + 5) | src.unsafe_get(i + 5))
    dst.unsafe_set(i + 6, dst.unsafe_get(i + 6) | src.unsafe_get(i + 6))
    dst.unsafe_set(i + 7, dst.unsafe_get(i + 7) | src.unsafe_get(i + 7))
    i += 8
  }
  true
}

///|
/// Computes the bitwise intersection (`self &= other`) in place.
///
/// Returns `true` when `self.num_blocks() == other.num_blocks()`, or `false`
/// without mutating `self` when block counts differ.
pub fn SplitBlockBloom::intersect_with(
  self : SplitBlockBloom,
  other : SplitBlockBloom,
) -> Bool {
  guard self.block_mask == other.block_mask else { return false }
  let dst = self.blocks
  let src = other.blocks
  let n = dst.length()
  let mut i = 0
  while i < n {
    dst.unsafe_set(i, dst.unsafe_get(i) & src.unsafe_get(i))
    dst.unsafe_set(i + 1, dst.unsafe_get(i + 1) & src.unsafe_get(i + 1))
    dst.unsafe_set(i + 2, dst.unsafe_get(i + 2) & src.unsafe_get(i + 2))
    dst.unsafe_set(i + 3, dst.unsafe_get(i + 3) & src.unsafe_get(i + 3))
    dst.unsafe_set(i + 4, dst.unsafe_get(i + 4) & src.unsafe_get(i + 4))
    dst.unsafe_set(i + 5, dst.unsafe_get(i + 5) & src.unsafe_get(i + 5))
    dst.unsafe_set(i + 6, dst.unsafe_get(i + 6) & src.unsafe_get(i + 6))
    dst.unsafe_set(i + 7, dst.unsafe_get(i + 7) & src.unsafe_get(i + 7))
    i += 8
  }
  true
}

///|
/// Clears all bits in place while retaining the allocated block capacity.
pub fn SplitBlockBloom::clear(self : SplitBlockBloom) -> Unit {
  self.blocks.fill(0)
}

///|
/// Returns an independent deep copy of `self`.
pub fn SplitBlockBloom::copy(self : SplitBlockBloom) -> SplitBlockBloom {
  {
    blocks: self.blocks.copy(),
    block_mask: self.block_mask,
    block_shift: self.block_shift,
  }
}

///|
/// Serializes the filter into Apache Parquet-compatible little-endian 32-byte
/// blocks.
pub fn SplitBlockBloom::to_bytes(self : SplitBlockBloom) -> Bytes {
  let blocks = self.blocks
  let words = blocks.length()
  let buf = FixedArray::make(words << 2, b'\x00')
  for w in 0..<words {
    let v = blocks.unsafe_get(w)
    let off = w << 2
    buf.unsafe_set(off, (v & 0xFF).to_byte())
    buf.unsafe_set(off + 1, ((v >> 8) & 0xFF).to_byte())
    buf.unsafe_set(off + 2, ((v >> 16) & 0xFF).to_byte())
    buf.unsafe_set(off + 3, ((v >> 24) & 0xFF).to_byte())
  }
  Bytes::from_array(buf)
}

///|
pub impl Eq for SplitBlockBloom with fn equal(self, other) {
  guard self.block_mask == other.block_mask else { false }
  let a = self.blocks
  let b = other.blocks
  let n = a.length()
  for i in 0..<n {
    if a.unsafe_get(i) != b.unsafe_get(i) {
      return false
    }
  }
  true
}

///|
pub impl @debug.Debug for SplitBlockBloom with fn to_repr(self) {
  @debug.Repr::opaque_(
    "SplitBlockBloom",
    Repr((self.num_blocks(), self.byte_size())),
  )
}
