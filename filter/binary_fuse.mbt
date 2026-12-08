// Static 3-wise Binary Fuse Filters (`BinaryFuse8` and `BinaryFuse16`),
// following Graf & Lemire (ACM JEA 2022, `fastfilter` / Rust `xorf`).
//
// SAFETY NOTE
// For every non-empty `BinaryFuse8` / `BinaryFuse16`:
// - `seg_len` is a power of two in `[4, BFUSE_MAX_SEG_LEN]` and
//   `seg_mask == seg_len - 1`;
// - `seg_count >= 1`, `seg_count_len == seg_count * seg_len <= BFUSE_MAX_SEG_COUNT_LEN`,
//   and `fingerprints.length() == (seg_count + 2) * seg_len == seg_count_len + 2 * seg_len`
//   (proved overflow-free by `bfuse_seg_count_len` and `bfuse_array_len`).
// - For any mixed hash `(h_hi, h_lo)`:
//   - `h0 = bfuse_fastrange32(h_hi, seg_count_len)` lies in `[0, seg_count_len)`;
//   - `h1 = bfuse_h1_base(h0, seg_len, seg_count_len) ^ ((h_lo >>> 14) & seg_mask)`
//     stays inside the aligned `seg_len`-block of `h0 + seg_len`, strictly in
//     `[seg_len, seg_count_len + seg_len)`;
//   - `h2 = bfuse_h2_base(h0, seg_len, seg_count_len) ^ (h_lo & seg_mask)`
//     stays inside the aligned `seg_len`-block of `h0 + 2 * seg_len`, strictly
//     in `[2 * seg_len, array_len)`.
// - Because their `seg_len`-aligned block indices are `b`, `b + 1`, and `b + 2`,
//   `h0`, `h1`, and `h2` are always pairwise distinct and strictly in bounds.

///|
const BFUSE_MAX_RETRIES : Int32 = 100

///|
const BFUSE_MAX_KEYS : Int32 = 200000000

///|
const BFUSE_HEADER_BYTES : Int32 = 24

///|
const BFUSE_MAGIC_8 : Int32 = 0x38304642 // "BF08" little-endian

///|
const BFUSE_MAGIC_16 : Int32 = 0x36314642 // "BF16" little-endian

///|
const BFUSE_INIT_SEED : UInt64 = 0x726B2B9D438B9D4DUL

///|
const BFUSE_SEED_STEP : UInt64 = 0x9E3779B97F4A7C15UL

///|
/// Computes Graf & Lemire's 3-wise Binary Fuse power-of-two segment length in
/// `[4, 262144]` for `n >= 1` keys.
fn bfuse_segment_length(n : Int32) -> Int32 {
  guard n > 1 else { return 4 }
  let raw = (@math.ln(n.to_double()) / @math.ln(3.33) + 2.25).floor().to_int()
  let exp = if raw > 18 { 18 } else { raw }
  1 << exp
}

///|
/// Computes Graf & Lemire's 3-wise Binary Fuse sizing factor (`>= 1.125`).
fn bfuse_size_factor(n : Int32) -> Double {
  guard n > 1 else { return 1.125 }
  let ratio = @math.ln(1000000.0) / @math.ln(n.to_double())
  let clamped_ratio = if ratio > 1.0 { ratio } else { 1.0 }
  0.875 + 0.25 * clamped_ratio
}

///|
/// Computes `(seg_len, seg_count, seg_count_len, array_len)` for
/// `1 <= n <= BFUSE_MAX_KEYS`.
fn bfuse_params(n : Int32) -> (Int32, Int32, Int32, Int32) {
  let seg_len = bfuse_segment_length(n)
  let cap = (n.to_double() * bfuse_size_factor(n)).ceil().to_int()
  let mut seg_count = (cap + seg_len - 1) / seg_len - 2
  if seg_count < 1 {
    seg_count = 1
  }
  let seg_count_len = bfuse_seg_count_len(seg_count, seg_len)
  let array_len = bfuse_array_len(seg_count_len, seg_len)
  (seg_len, seg_count, seg_count_len, array_len)
}

///|
#inline
fn bfuse_fp16(h_hi : UInt32, h_lo : Int32) -> UInt16 {
  let mixed = h_lo.reinterpret_as_uint() ^ (h_hi >> 16) ^ h_hi
  (mixed & 0xFFFFU).to_uint16()
}

///|
#inline
fn bfuse_fp8(h_hi : UInt32, h_lo : Int32) -> Byte {
  let mixed = h_lo.reinterpret_as_uint() ^ (h_hi >> 16) ^ h_hi
  let folded = mixed ^ (mixed >> 8)
  (folded & 0xFFU).to_byte()
}

///|
#inline
fn bfuse_read_i32_le(bs : BytesView, off : Int32) -> Int32 {
  bs.unsafe_get(off).to_int() |
  (bs.unsafe_get(off + 1).to_int() << 8) |
  (bs.unsafe_get(off + 2).to_int() << 16) |
  (bs.unsafe_get(off + 3).to_int() << 24)
}

///|
#inline
fn bfuse_write_i32_le(buf : FixedArray[Byte], off : Int32, v : Int32) -> Unit {
  buf.unsafe_set(off, (v & 0xFF).to_byte())
  buf.unsafe_set(off + 1, ((v >> 8) & 0xFF).to_byte())
  buf.unsafe_set(off + 2, ((v >> 16) & 0xFF).to_byte())
  buf.unsafe_set(off + 3, ((v >> 24) & 0xFF).to_byte())
}

///|
/// Deduplicates a slice of 64-bit hashes by sorting a copy and collapsing
/// adjacent equal values.
fn bfuse_dedup_hashes(hashes : ArrayView[UInt64]) -> FixedArray[UInt64] {
  let n = hashes.length()
  let arr : Array[UInt64] = Array(capacity=n)
  for i in 0..<n {
    arr.push(hashes.unsafe_get(i))
  }
  arr.sort()
  let mut unique = 1
  for i in 1..<n {
    if arr.unsafe_get(i) != arr.unsafe_get(unique - 1) {
      arr.unsafe_set(unique, arr.unsafe_get(i))
      unique += 1
    }
  }
  let out = FixedArray::make(unique, 0UL)
  for i in 0..<unique {
    out.unsafe_set(i, arr.unsafe_get(i))
  }
  out
}

///|
/// Shared 3-wise Binary Fuse peeling solver.
///
/// Attempts direct `O(n)` peeling first (zero sort overhead for unique inputs);
/// if attempt 0 fails, deduplicates `hashes` once and retries deterministically
/// up to `BFUSE_MAX_RETRIES` seeds.
///
/// On success returns `(unique_size, seed, seg_len, seg_count, seg_count_len,
/// array_len, reverse_order, reverse_h)`.
fn bfuse_solve_peeling_with_limit(
  hashes : ArrayView[UInt64],
  max_retries : Int32,
) -> (
  Int32,
  UInt64,
  Int32,
  Int32,
  Int32,
  Int32,
  FixedArray[UInt64],
  FixedArray[Byte],
)? {
  let orig_n = hashes.length()
  let mut keys = FixedArray::make(orig_n, 0UL)
  for i in 0..<orig_n {
    keys.unsafe_set(i, hashes.unsafe_get(i))
  }
  let mut n = orig_n
  let mut deduped = false
  let (sl, sc, scl, al) = bfuse_params(n)
  let mut seg_len = sl
  let mut seg_mask = sl - 1
  let mut seg_count = sc
  let mut seg_count_len = scl
  let mut array_len = al

  let mut t2count = FixedArray::make(array_len, 0)
  let mut t2hash = FixedArray::make(array_len, 0UL)
  let mut alone = FixedArray::make(array_len, 0)
  let mut reverse_order = FixedArray::make(n, 0UL)
  let mut reverse_h = FixedArray::make(n, b'\x00')

  let mut seed = BFUSE_INIT_SEED
  for attempt in 0..<max_retries {
    if attempt > 0 {
      t2count.fill(0)
      t2hash.fill(0UL)
    }
    for i in 0..<n {
      let key = keys.unsafe_get(i)
      let mixed = @hash.mix64(key + seed)
      let h_hi = (mixed >> 32).to_uint()
      let h_lo = mixed.to_int()
      let h0 = bfuse_fastrange32(h_hi, seg_count_len)
      let h1 = bfuse_h1_base(h0, seg_len, seg_count_len) ^
        ((h_lo.reinterpret_as_uint() >> 14).reinterpret_as_int() & seg_mask)
      let h2 = bfuse_h2_base(h0, seg_len, seg_count_len) ^ (h_lo & seg_mask)
      t2count.unsafe_set(h0, t2count.unsafe_get(h0) + 1)
      t2hash.unsafe_set(h0, t2hash.unsafe_get(h0) ^ key)
      t2count.unsafe_set(h1, t2count.unsafe_get(h1) + 1)
      t2hash.unsafe_set(h1, t2hash.unsafe_get(h1) ^ key)
      t2count.unsafe_set(h2, t2count.unsafe_get(h2) + 1)
      t2hash.unsafe_set(h2, t2hash.unsafe_get(h2) ^ key)
    }

    let mut alone_top = 0
    for i in 0..<array_len {
      if t2count.unsafe_get(i) == 1 {
        alone.unsafe_set(alone_top, i)
        alone_top += 1
      }
    }

    let mut stack_size = 0
    while alone_top > 0 {
      alone_top -= 1
      let idx = alone.unsafe_get(alone_top)
      if t2count.unsafe_get(idx) == 1 {
        let key = t2hash.unsafe_get(idx)
        let mixed = @hash.mix64(key + seed)
        let h_hi = (mixed >> 32).to_uint()
        let h_lo = mixed.to_int()
        let h0 = bfuse_fastrange32(h_hi, seg_count_len)
        let h1 = bfuse_h1_base(h0, seg_len, seg_count_len) ^
          ((h_lo.reinterpret_as_uint() >> 14).reinterpret_as_int() & seg_mask)
        let h2 = bfuse_h2_base(h0, seg_len, seg_count_len) ^ (h_lo & seg_mask)
        let found : Byte = if idx == h0 {
          b'\x00'
        } else if idx == h1 {
          b'\x01'
        } else {
          b'\x02'
        }
        reverse_order.unsafe_set(stack_size, key)
        reverse_h.unsafe_set(stack_size, found)
        stack_size += 1

        let c0 = t2count.unsafe_get(h0) - 1
        t2count.unsafe_set(h0, c0)
        t2hash.unsafe_set(h0, t2hash.unsafe_get(h0) ^ key)
        if c0 == 1 {
          alone.unsafe_set(alone_top, h0)
          alone_top += 1
        }

        let c1 = t2count.unsafe_get(h1) - 1
        t2count.unsafe_set(h1, c1)
        t2hash.unsafe_set(h1, t2hash.unsafe_get(h1) ^ key)
        if c1 == 1 {
          alone.unsafe_set(alone_top, h1)
          alone_top += 1
        }

        let c2 = t2count.unsafe_get(h2) - 1
        t2count.unsafe_set(h2, c2)
        t2hash.unsafe_set(h2, t2hash.unsafe_get(h2) ^ key)
        if c2 == 1 {
          alone.unsafe_set(alone_top, h2)
          alone_top += 1
        }
      }
    }

    if stack_size == n {
      return Some(
        (
          n, seed, seg_len, seg_count, seg_count_len, array_len, reverse_order, reverse_h,
        ),
      )
    }

    // First failure: deduplicate once in case caller provided duplicate hashes.
    if !deduped {
      deduped = true
      let uniq = bfuse_dedup_hashes(hashes)
      let uniq_len = uniq.length()
      if uniq_len < n {
        keys = uniq
        n = uniq_len
        let (nsl, nsc, nscl, nal) = bfuse_params(n)
        seg_len = nsl
        seg_mask = nsl - 1
        seg_count = nsc
        seg_count_len = nscl
        array_len = nal
        t2count = FixedArray::make(array_len, 0)
        t2hash = FixedArray::make(array_len, 0UL)
        alone = FixedArray::make(array_len, 0)
        reverse_order = FixedArray::make(n, 0UL)
        reverse_h = FixedArray::make(n, b'\x00')
      }
    }
    seed = @hash.mix64(seed + BFUSE_SEED_STEP)
  }
  None
}

///|
fn bfuse_check_size(n : Int32) -> Bool {
  n <= BFUSE_MAX_KEYS
}

// ============================================================================
// BinaryFuse8 — Static ~9 bits/key, ~0.39% FPR (2^-8) 3-wise Binary Fuse Filter
// ============================================================================

///|
/// An immutable, ultra-compact 8-bit 3-wise Binary Fuse Filter
/// (Graf & Lemire 2022) achieving `~9` bits/key at `~0.39%` (`1/256`) false
/// positive rate with 3 byte loads and 2 XORs per lookup.
///
/// Constructed offline from a static key set (`from_hashes`, `from_bytes_keys`,
/// `from_strings`, `from_ints`), automatically deduplicating repeated keys and
/// retrying deterministic seeds until 3-hypergraph peeling converges:
/// - **Zero false negatives**: every source key tests positive;
/// - **Compact static footprint**: `~1.125` bytes/key (`~9` bits/key) for large
///   sets — smaller than Bloom filters at the same false-positive rate;
/// - **Portable wire format**: `to_bytes()` / `from_bytes()` encode a 24-byte
///   little-endian header (`"BF08"`) followed by the raw fingerprint bytes;
/// - **Bit-exact cross-backend parity** across `wasm`, `wasm-gc`, `js`, and
///   `native` (with zero-`BigInt` 32-bit `contains_int` on `js`).
///
/// # Example
/// ```mbt check
/// test {
///   let bf = @filter.BinaryFuse8::from_strings(["alpha", "beta", "gamma"]).unwrap()
///   assert_eq(bf.length(), 3)
///   assert_true(bf.contains_string("alpha"))
///   assert_true(bf.contains_string("gamma"))
///   assert_eq(@filter.BinaryFuse8::from_bytes(bf.to_bytes()), Some(bf))
/// }
/// ```
pub struct BinaryFuse8 {
  priv fingerprints : FixedArray[Byte]
  priv size : Int32
  priv seed : UInt64
  priv seed_lo : Int32
  priv seed_hi : Int32
  priv seg_len : Int32
  priv seg_mask : Int32
  priv seg_count : Int32
  priv seg_count_len : Int32
}

///|
fn BinaryFuse8::empty() -> BinaryFuse8 {
  {
    fingerprints: FixedArray::make(0, b'\x00'),
    size: 0,
    seed: 0UL,
    seed_lo: 0,
    seed_hi: 0,
    seg_len: 1,
    seg_mask: 0,
    seg_count: 1,
    seg_count_len: 1,
  }
}

///|
/// Builds an immutable `BinaryFuse8` filter from 64-bit key hashes
/// (automatically deduplicating repeated hashes).
///
/// Returns `None` if construction exceeds supported capacity or does not
/// converge within the retry budget.
fn BinaryFuse8::from_hashes_with_limit(
  hashes : ArrayView[UInt64],
  max_retries : Int32,
) -> BinaryFuse8? {
  let len = hashes.length()
  guard len > 0 else { return Some(BinaryFuse8::empty()) }
  guard bfuse_check_size(len) else { return None }
  guard bfuse_solve_peeling_with_limit(hashes, max_retries)
    is Some(
      (
        size,
        seed,
        seg_len,
        seg_count,
        seg_count_len,
        array_len,
        reverse_order,
        reverse_h,
      ),
    ) else {
    return None
  }
  let seg_mask = seg_len - 1
  let fingerprints = FixedArray::make(array_len, b'\x00')
  let mut i = size - 1
  while i >= 0 {
    let key = reverse_order.unsafe_get(i)
    let found = reverse_h.unsafe_get(i)
    let mixed = @hash.mix64(key + seed)
    let h_hi = (mixed >> 32).to_uint()
    let h_lo = mixed.to_int()
    let h0 = bfuse_fastrange32(h_hi, seg_count_len)
    let h1 = bfuse_h1_base(h0, seg_len, seg_count_len) ^
      ((h_lo.reinterpret_as_uint() >> 14).reinterpret_as_int() & seg_mask)
    let h2 = bfuse_h2_base(h0, seg_len, seg_count_len) ^ (h_lo & seg_mask)
    let fp = bfuse_fp8(h_hi, h_lo)
    if found == b'\x00' {
      fingerprints.unsafe_set(
        h0,
        fp ^ fingerprints.unsafe_get(h1) ^ fingerprints.unsafe_get(h2),
      )
    } else if found == b'\x01' {
      fingerprints.unsafe_set(
        h1,
        fp ^ fingerprints.unsafe_get(h0) ^ fingerprints.unsafe_get(h2),
      )
    } else {
      fingerprints.unsafe_set(
        h2,
        fp ^ fingerprints.unsafe_get(h0) ^ fingerprints.unsafe_get(h1),
      )
    }
    i -= 1
  }
  Some({
    fingerprints,
    size,
    seed,
    seed_lo: seed.to_int(),
    seed_hi: (seed >> 32).to_int(),
    seg_len,
    seg_mask,
    seg_count,
    seg_count_len,
  })
}

///|
/// Builds an immutable `BinaryFuse8` filter from 64-bit key hashes
/// (automatically deduplicating repeated hashes).
///
/// Returns `None` if construction exceeds supported capacity or does not
/// converge within the retry budget.
pub fn BinaryFuse8::from_hashes(hashes : ArrayView[UInt64]) -> BinaryFuse8? {
  BinaryFuse8::from_hashes_with_limit(hashes, BFUSE_MAX_RETRIES)
}

///|
/// Builds a `BinaryFuse8` filter from byte-slice keys hashed with
/// `@hash.hash_bytes`.
pub fn BinaryFuse8::from_bytes_keys(
  keys : ArrayView[BytesView],
) -> BinaryFuse8? {
  let n = keys.length()
  let hashes = FixedArray::make(n, 0UL)
  for i in 0..<n {
    hashes.unsafe_set(i, @hash.hash_bytes(keys.unsafe_get(i)))
  }
  BinaryFuse8::from_hashes(hashes)
}

///|
/// Builds a `BinaryFuse8` filter from string-slice keys hashed with
/// `@hash.hash_string`.
pub fn BinaryFuse8::from_strings(keys : ArrayView[StringView]) -> BinaryFuse8? {
  let n = keys.length()
  let hashes = FixedArray::make(n, 0UL)
  for i in 0..<n {
    hashes.unsafe_set(i, @hash.hash_string(keys.unsafe_get(i)))
  }
  BinaryFuse8::from_hashes(hashes)
}

///|
/// Builds a `BinaryFuse8` filter from 32-bit integer keys hashed with
/// `@hash.hash_int`.
pub fn BinaryFuse8::from_ints(keys : ArrayView[Int32]) -> BinaryFuse8? {
  let n = keys.length()
  let hashes = FixedArray::make(n, 0UL)
  for i in 0..<n {
    hashes.unsafe_set(i, @hash.hash_int(keys.unsafe_get(i)))
  }
  BinaryFuse8::from_hashes(hashes)
}

///|
/// Deserializes a `BinaryFuse8` filter from bytes produced by `to_bytes()`.
///
/// Returns `None` if the header magic (`"BF08"`), segment invariants, or
/// payload byte length are invalid.
pub fn BinaryFuse8::from_bytes(bytes : BytesView) -> BinaryFuse8? {
  let nbytes = bytes.length()
  guard nbytes >= BFUSE_HEADER_BYTES else { return None }
  guard bfuse_read_i32_le(bytes, 0) == BFUSE_MAGIC_8 else { return None }
  let size = bfuse_read_i32_le(bytes, 4)
  guard size >= 0 else { return None }
  let seed_lo = bfuse_read_i32_le(bytes, 8)
  let seed_hi = bfuse_read_i32_le(bytes, 12)
  let seed = (seed_hi.reinterpret_as_uint().to_uint64() << 32) |
    seed_lo.reinterpret_as_uint().to_uint64()
  let seg_len = bfuse_read_i32_le(bytes, 16)
  let seg_count = bfuse_read_i32_le(bytes, 20)
  if size == 0 {
    guard nbytes == BFUSE_HEADER_BYTES else { return None }
    return Some(BinaryFuse8::empty())
  }
  guard seg_len >= 4 &&
    seg_len <= BFUSE_MAX_SEG_LEN &&
    (seg_len & (seg_len - 1)) == 0 else {
    return None
  }
  guard seg_count >= 1 && seg_count <= BFUSE_MAX_SEG_COUNT_LEN / seg_len else {
    return None
  }
  let seg_count_len = bfuse_seg_count_len(seg_count, seg_len)
  let array_len = bfuse_array_len(seg_count_len, seg_len)
  guard nbytes == BFUSE_HEADER_BYTES + array_len else { return None }
  let fingerprints = FixedArray::make(array_len, b'\x00')
  for i in 0..<array_len {
    fingerprints.unsafe_set(i, bytes.unsafe_get(BFUSE_HEADER_BYTES + i))
  }
  Some({
    fingerprints,
    size,
    seed,
    seed_lo,
    seed_hi,
    seg_len,
    seg_mask: seg_len - 1,
    seg_count,
    seg_count_len,
  })
}

///|
/// Returns the number of unique source keys encoded in the filter.
pub fn BinaryFuse8::length(self : BinaryFuse8) -> Int32 {
  self.size
}

///|
/// Returns `true` when zero keys are encoded.
pub fn BinaryFuse8::is_empty(self : BinaryFuse8) -> Bool {
  self.size == 0
}

///|
/// Returns the fingerprint storage size in bytes (excluding the 24-byte
/// serialization header).
pub fn BinaryFuse8::byte_size(self : BinaryFuse8) -> Int32 {
  self.fingerprints.length()
}

///|
/// Returns the average fingerprint storage cost in bits per unique key (`0.0`
/// for an empty filter).
pub fn BinaryFuse8::bits_per_key(self : BinaryFuse8) -> Double {
  guard self.size > 0 else { 0.0 }
  self.fingerprints.length().to_double() * 8.0 / self.size.to_double()
}

///|
#inline
fn BinaryFuse8::contains_mixed(
  self : BinaryFuse8,
  h_hi : UInt32,
  h_lo : Int32,
) -> Bool {
  let seg_len = self.seg_len
  let seg_mask = self.seg_mask
  let seg_count_len = self.seg_count_len
  let h0 = bfuse_fastrange32(h_hi, seg_count_len)
  let h1 = bfuse_h1_base(h0, seg_len, seg_count_len) ^
    ((h_lo.reinterpret_as_uint() >> 14).reinterpret_as_int() & seg_mask)
  let h2 = bfuse_h2_base(h0, seg_len, seg_count_len) ^ (h_lo & seg_mask)
  let fps = self.fingerprints
  let got = fps.unsafe_get(h0) ^ fps.unsafe_get(h1) ^ fps.unsafe_get(h2)
  got == bfuse_fp8(h_hi, h_lo)
}

///|
/// Tests membership of a precomputed 64-bit hash value.
pub fn BinaryFuse8::contains_hash(self : BinaryFuse8, hash : UInt64) -> Bool {
  guard self.size > 0 else { return false }
  let mixed = @hash.mix64(hash + self.seed)
  self.contains_mixed((mixed >> 32).to_uint(), mixed.to_int())
}

///|
/// Tests membership of a byte slice hashed with `@hash.hash_bytes`.
pub fn BinaryFuse8::contains_bytes(
  self : BinaryFuse8,
  data : BytesView,
) -> Bool {
  self.contains_hash(@hash.hash_bytes(data))
}

///|
/// Tests membership of a string slice hashed with `@hash.hash_string`.
pub fn BinaryFuse8::contains_string(
  self : BinaryFuse8,
  data : StringView,
) -> Bool {
  self.contains_hash(@hash.hash_string(data))
}

///|
/// Tests membership of a 64-bit signed integer hashed with `@hash.hash_int64`.
pub fn BinaryFuse8::contains_int64(self : BinaryFuse8, value : Int64) -> Bool {
  self.contains_hash(@hash.hash_int64(value))
}

///|
/// Tests membership of a 64-bit unsigned integer hashed with
/// `@hash.hash_uint64`.
pub fn BinaryFuse8::contains_uint64(self : BinaryFuse8, value : UInt64) -> Bool {
  self.contains_hash(@hash.hash_uint64(value))
}

///|
/// Serializes `self` into a portable little-endian byte buffer (24-byte
/// `"BF08"` header + fingerprint array).
pub fn BinaryFuse8::to_bytes(self : BinaryFuse8) -> Bytes {
  let n = self.fingerprints.length()
  let buf = FixedArray::make(BFUSE_HEADER_BYTES + n, b'\x00')
  bfuse_write_i32_le(buf, 0, BFUSE_MAGIC_8)
  bfuse_write_i32_le(buf, 4, self.size)
  bfuse_write_i32_le(buf, 8, self.seed_lo)
  bfuse_write_i32_le(buf, 12, self.seed_hi)
  bfuse_write_i32_le(buf, 16, self.seg_len)
  bfuse_write_i32_le(buf, 20, self.seg_count)
  let fps = self.fingerprints
  for i in 0..<n {
    buf.unsafe_set(BFUSE_HEADER_BYTES + i, fps.unsafe_get(i))
  }
  Bytes::from_array(buf)
}

///|
pub impl Eq for BinaryFuse8 with fn equal(self, other) {
  guard self.size == other.size &&
    self.seed == other.seed &&
    self.seg_len == other.seg_len &&
    self.seg_count == other.seg_count else {
    false
  }
  let a = self.fingerprints
  let b = other.fingerprints
  let n = a.length()
  for i in 0..<n {
    if a.unsafe_get(i) != b.unsafe_get(i) {
      return false
    }
  }
  true
}

///|
pub impl @debug.Debug for BinaryFuse8 with fn to_repr(self) {
  @debug.Repr::opaque_("BinaryFuse8", Repr((self.size, self.byte_size())))
}

// ============================================================================
// BinaryFuse16 — Static ~18 bits/key, ~0.0015% FPR (2^-16) 3-wise Binary Fuse
// ============================================================================

///|
/// An immutable, high-precision 16-bit 3-wise Binary Fuse Filter
/// (Graf & Lemire 2022) achieving `~18` bits/key at `~0.0015%` (`1/65,536`)
/// false positive rate with 3 `UInt16` loads and 2 XORs per lookup.
///
/// # Example
/// ```mbt check
/// test {
///   let bf = @filter.BinaryFuse16::from_ints([10, 20, 30, 40]).unwrap()
///   assert_eq(bf.length(), 4)
///   assert_true(bf.contains_int(20))
///   assert_eq(@filter.BinaryFuse16::from_bytes(bf.to_bytes()), Some(bf))
/// }
/// ```
pub struct BinaryFuse16 {
  priv fingerprints : FixedArray[UInt16]
  priv size : Int32
  priv seed : UInt64
  priv seed_lo : Int32
  priv seed_hi : Int32
  priv seg_len : Int32
  priv seg_mask : Int32
  priv seg_count : Int32
  priv seg_count_len : Int32
}

///|
fn BinaryFuse16::empty() -> BinaryFuse16 {
  {
    fingerprints: FixedArray::make(0, 0),
    size: 0,
    seed: 0UL,
    seed_lo: 0,
    seed_hi: 0,
    seg_len: 1,
    seg_mask: 0,
    seg_count: 1,
    seg_count_len: 1,
  }
}

///|
/// Builds an immutable `BinaryFuse16` filter from 64-bit key hashes
/// (automatically deduplicating repeated hashes).
fn BinaryFuse16::from_hashes_with_limit(
  hashes : ArrayView[UInt64],
  max_retries : Int32,
) -> BinaryFuse16? {
  let len = hashes.length()
  guard len > 0 else { return Some(BinaryFuse16::empty()) }
  guard bfuse_check_size(len) else { return None }
  guard bfuse_solve_peeling_with_limit(hashes, max_retries)
    is Some(
      (
        size,
        seed,
        seg_len,
        seg_count,
        seg_count_len,
        array_len,
        reverse_order,
        reverse_h,
      ),
    ) else {
    return None
  }
  let seg_mask = seg_len - 1
  let fingerprints : FixedArray[UInt16] = FixedArray::make(array_len, 0)
  let mut i = size - 1
  while i >= 0 {
    let key = reverse_order.unsafe_get(i)
    let found = reverse_h.unsafe_get(i)
    let mixed = @hash.mix64(key + seed)
    let h_hi = (mixed >> 32).to_uint()
    let h_lo = mixed.to_int()
    let h0 = bfuse_fastrange32(h_hi, seg_count_len)
    let h1 = bfuse_h1_base(h0, seg_len, seg_count_len) ^
      ((h_lo.reinterpret_as_uint() >> 14).reinterpret_as_int() & seg_mask)
    let h2 = bfuse_h2_base(h0, seg_len, seg_count_len) ^ (h_lo & seg_mask)
    let fp = bfuse_fp16(h_hi, h_lo)
    if found == b'\x00' {
      fingerprints.unsafe_set(
        h0,
        fp ^ fingerprints.unsafe_get(h1) ^ fingerprints.unsafe_get(h2),
      )
    } else if found == b'\x01' {
      fingerprints.unsafe_set(
        h1,
        fp ^ fingerprints.unsafe_get(h0) ^ fingerprints.unsafe_get(h2),
      )
    } else {
      fingerprints.unsafe_set(
        h2,
        fp ^ fingerprints.unsafe_get(h0) ^ fingerprints.unsafe_get(h1),
      )
    }
    i -= 1
  }
  Some({
    fingerprints,
    size,
    seed,
    seed_lo: seed.to_int(),
    seed_hi: (seed >> 32).to_int(),
    seg_len,
    seg_mask,
    seg_count,
    seg_count_len,
  })
}

///|
/// Builds an immutable `BinaryFuse16` filter from 64-bit key hashes
/// (automatically deduplicating repeated hashes).
pub fn BinaryFuse16::from_hashes(hashes : ArrayView[UInt64]) -> BinaryFuse16? {
  BinaryFuse16::from_hashes_with_limit(hashes, BFUSE_MAX_RETRIES)
}

///|
/// Builds a `BinaryFuse16` filter from byte-slice keys hashed with
/// `@hash.hash_bytes`.
pub fn BinaryFuse16::from_bytes_keys(
  keys : ArrayView[BytesView],
) -> BinaryFuse16? {
  let n = keys.length()
  let hashes = FixedArray::make(n, 0UL)
  for i in 0..<n {
    hashes.unsafe_set(i, @hash.hash_bytes(keys.unsafe_get(i)))
  }
  BinaryFuse16::from_hashes(hashes)
}

///|
/// Builds a `BinaryFuse16` filter from string-slice keys hashed with
/// `@hash.hash_string`.
pub fn BinaryFuse16::from_strings(
  keys : ArrayView[StringView],
) -> BinaryFuse16? {
  let n = keys.length()
  let hashes = FixedArray::make(n, 0UL)
  for i in 0..<n {
    hashes.unsafe_set(i, @hash.hash_string(keys.unsafe_get(i)))
  }
  BinaryFuse16::from_hashes(hashes)
}

///|
/// Builds a `BinaryFuse16` filter from 32-bit integer keys hashed with
/// `@hash.hash_int`.
pub fn BinaryFuse16::from_ints(keys : ArrayView[Int32]) -> BinaryFuse16? {
  let n = keys.length()
  let hashes = FixedArray::make(n, 0UL)
  for i in 0..<n {
    hashes.unsafe_set(i, @hash.hash_int(keys.unsafe_get(i)))
  }
  BinaryFuse16::from_hashes(hashes)
}

///|
/// Deserializes a `BinaryFuse16` filter from bytes produced by `to_bytes()`.
///
/// Returns `None` if the header magic (`"BF16"`), segment invariants, or
/// payload byte length are invalid.
pub fn BinaryFuse16::from_bytes(bytes : BytesView) -> BinaryFuse16? {
  let nbytes = bytes.length()
  guard nbytes >= BFUSE_HEADER_BYTES else { return None }
  guard bfuse_read_i32_le(bytes, 0) == BFUSE_MAGIC_16 else { return None }
  let size = bfuse_read_i32_le(bytes, 4)
  guard size >= 0 else { return None }
  let seed_lo = bfuse_read_i32_le(bytes, 8)
  let seed_hi = bfuse_read_i32_le(bytes, 12)
  let seed = (seed_hi.reinterpret_as_uint().to_uint64() << 32) |
    seed_lo.reinterpret_as_uint().to_uint64()
  let seg_len = bfuse_read_i32_le(bytes, 16)
  let seg_count = bfuse_read_i32_le(bytes, 20)
  if size == 0 {
    guard nbytes == BFUSE_HEADER_BYTES else { return None }
    return Some(BinaryFuse16::empty())
  }
  guard seg_len >= 4 &&
    seg_len <= BFUSE_MAX_SEG_LEN &&
    (seg_len & (seg_len - 1)) == 0 else {
    return None
  }
  guard seg_count >= 1 && seg_count <= BFUSE_MAX_SEG_COUNT_LEN / seg_len else {
    return None
  }
  let seg_count_len = bfuse_seg_count_len(seg_count, seg_len)
  let array_len = bfuse_array_len(seg_count_len, seg_len)
  guard nbytes == BFUSE_HEADER_BYTES + (array_len << 1) else { return None }
  let fingerprints : FixedArray[UInt16] = FixedArray::make(array_len, 0)
  for i in 0..<array_len {
    let off = BFUSE_HEADER_BYTES + (i << 1)
    let lo = bytes.unsafe_get(off).to_int()
    let hi = bytes.unsafe_get(off + 1).to_int()
    fingerprints.unsafe_set(i, (lo | (hi << 8)).to_uint16())
  }
  Some({
    fingerprints,
    size,
    seed,
    seed_lo,
    seed_hi,
    seg_len,
    seg_mask: seg_len - 1,
    seg_count,
    seg_count_len,
  })
}

///|
/// Returns the number of unique source keys encoded in the filter.
pub fn BinaryFuse16::length(self : BinaryFuse16) -> Int32 {
  self.size
}

///|
/// Returns `true` when zero keys are encoded.
pub fn BinaryFuse16::is_empty(self : BinaryFuse16) -> Bool {
  self.size == 0
}

///|
/// Returns the fingerprint storage size in bytes (`2 * array_len`, excluding
/// the 24-byte serialization header).
pub fn BinaryFuse16::byte_size(self : BinaryFuse16) -> Int32 {
  self.fingerprints.length() << 1
}

///|
/// Returns the average fingerprint storage cost in bits per unique key (`0.0`
/// for an empty filter).
pub fn BinaryFuse16::bits_per_key(self : BinaryFuse16) -> Double {
  guard self.size > 0 else { 0.0 }
  self.fingerprints.length().to_double() * 16.0 / self.size.to_double()
}

///|
#inline
fn BinaryFuse16::contains_mixed(
  self : BinaryFuse16,
  h_hi : UInt32,
  h_lo : Int32,
) -> Bool {
  let seg_len = self.seg_len
  let seg_mask = self.seg_mask
  let seg_count_len = self.seg_count_len
  let h0 = bfuse_fastrange32(h_hi, seg_count_len)
  let h1 = bfuse_h1_base(h0, seg_len, seg_count_len) ^
    ((h_lo.reinterpret_as_uint() >> 14).reinterpret_as_int() & seg_mask)
  let h2 = bfuse_h2_base(h0, seg_len, seg_count_len) ^ (h_lo & seg_mask)
  let fps = self.fingerprints
  let got = fps.unsafe_get(h0) ^ fps.unsafe_get(h1) ^ fps.unsafe_get(h2)
  got == bfuse_fp16(h_hi, h_lo)
}

///|
/// Tests membership of a precomputed 64-bit hash value.
pub fn BinaryFuse16::contains_hash(self : BinaryFuse16, hash : UInt64) -> Bool {
  guard self.size > 0 else { return false }
  let mixed = @hash.mix64(hash + self.seed)
  self.contains_mixed((mixed >> 32).to_uint(), mixed.to_int())
}

///|
/// Tests membership of a byte slice hashed with `@hash.hash_bytes`.
pub fn BinaryFuse16::contains_bytes(
  self : BinaryFuse16,
  data : BytesView,
) -> Bool {
  self.contains_hash(@hash.hash_bytes(data))
}

///|
/// Tests membership of a string slice hashed with `@hash.hash_string`.
pub fn BinaryFuse16::contains_string(
  self : BinaryFuse16,
  data : StringView,
) -> Bool {
  self.contains_hash(@hash.hash_string(data))
}

///|
/// Tests membership of a 64-bit signed integer hashed with `@hash.hash_int64`.
pub fn BinaryFuse16::contains_int64(self : BinaryFuse16, value : Int64) -> Bool {
  self.contains_hash(@hash.hash_int64(value))
}

///|
/// Tests membership of a 64-bit unsigned integer hashed with
/// `@hash.hash_uint64`.
pub fn BinaryFuse16::contains_uint64(
  self : BinaryFuse16,
  value : UInt64,
) -> Bool {
  self.contains_hash(@hash.hash_uint64(value))
}

///|
/// Serializes `self` into a portable little-endian byte buffer (24-byte
/// `"BF16"` header + little-endian 16-bit fingerprints).
pub fn BinaryFuse16::to_bytes(self : BinaryFuse16) -> Bytes {
  let n = self.fingerprints.length()
  let buf = FixedArray::make(BFUSE_HEADER_BYTES + (n << 1), b'\x00')
  bfuse_write_i32_le(buf, 0, BFUSE_MAGIC_16)
  bfuse_write_i32_le(buf, 4, self.size)
  bfuse_write_i32_le(buf, 8, self.seed_lo)
  bfuse_write_i32_le(buf, 12, self.seed_hi)
  bfuse_write_i32_le(buf, 16, self.seg_len)
  bfuse_write_i32_le(buf, 20, self.seg_count)
  let fps = self.fingerprints
  for i in 0..<n {
    let v = fps.unsafe_get(i).to_int()
    let off = BFUSE_HEADER_BYTES + (i << 1)
    buf.unsafe_set(off, (v & 0xFF).to_byte())
    buf.unsafe_set(off + 1, ((v >> 8) & 0xFF).to_byte())
  }
  Bytes::from_array(buf)
}

///|
pub impl Eq for BinaryFuse16 with fn equal(self, other) {
  guard self.size == other.size &&
    self.seed == other.seed &&
    self.seg_len == other.seg_len &&
    self.seg_count == other.seg_count else {
    false
  }
  let a = self.fingerprints
  let b = other.fingerprints
  let n = a.length()
  for i in 0..<n {
    if a.unsafe_get(i) != b.unsafe_get(i) {
      return false
    }
  }
  true
}

///|
pub impl @debug.Debug for BinaryFuse16 with fn to_repr(self) {
  @debug.Repr::opaque_("BinaryFuse16", Repr((self.size, self.byte_size())))
}
