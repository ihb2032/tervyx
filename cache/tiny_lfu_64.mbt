// Cache-line-blocked 64-bit packed 4-bit Count-Min Sketch for `wasm`,
// `wasm-gc`, and `native`.
//
// SAFETY NOTE
// `table` is a `FixedArray[UInt64]` of power-of-two length `words >= 8`
// (formally proved by `sketch_table_words`), organized into `words / 4 >= 2`
// contiguous 4-word (32-byte) blocks with `block_mask == (words >> 2) - 1`.
// Every lookup computes `base = (s & block_mask) << 2`, so `base`, `base + 1`,
// `base + 2`, and `base + 3` all lie strictly inside `[0, words)` and reside
// in the same 64-byte CPU cache line. Each 4-bit lane shift lies in
// `{0, 4, ..., 60}`.

///|
/// A compact 4-bit Count-Min frequency sketch with periodic halving aging,
/// modeled after Java Caffeine's cache-line-blocked `FrequencySketch`
/// (W-TinyLFU).
///
/// Tracks approximate item access frequencies in `0..=15` using 4 independent
/// hash rows colocated in a single 4-word (32-byte) block per key (16 four-bit
/// counters per 64-bit word on `wasm`, `wasm-gc`, and `native`; two
/// zero-`BigInt` 32-bit words per logical 64-bit row on `js`, producing
/// bit-exact identical estimates across all 4 targets).
///
/// Once `add_count()` reaches `sample_size()` (`10 * capacity()`), the sketch
/// automatically halves all counters via branchless 4× unrolled SWAR masking
/// to adapt to workload shifts.
///
/// # Example
/// ```mbt check
/// test {
///   let sketch = @cache.TinyLfuSketch(capacity=64)
///   for _ in 0..<5 {
///     sketch.increment("hot")
///   }
///   sketch.increment("cold")
///   assert_true(sketch.estimate("hot") >= 5)
///   assert_true(sketch.estimate("hot") > sketch.estimate("cold"))
/// }
/// ```
pub struct TinyLfuSketch {
  priv table : FixedArray[UInt64]
  priv block_mask : Int32
  priv sample_limit : Int32
  priv mut size : Int32
}

///|
/// Creates a `TinyLfuSketch` sized for `capacity` entries.
///
/// Table width rounds up to the next power of two `>= 8` (clamped to `2^26`),
/// giving 4 independent rows of `4 * capacity()` four-bit counters grouped in
/// 32-byte cache-local blocks and an aging threshold of `10 * capacity()`.
pub fn TinyLfuSketch::TinyLfuSketch(capacity~ : Int32 = 64) -> TinyLfuSketch {
  let words = sketch_table_words(capacity)
  let sample_limit = sketch_sample_size(words)
  {
    table: FixedArray::make(words, 0UL),
    block_mask: (words >> 2) - 1,
    sample_limit,
    size: 0,
  }
}

///|
/// Returns the logical table width in 64-bit counter words (a power of two
/// `>= 8`).
#inline
pub fn TinyLfuSketch::capacity(self : TinyLfuSketch) -> Int32 {
  (self.block_mask + 1) << 2
}

///|
/// Returns the number of increments before automatic halving aging triggers
/// (`10 * capacity()`).
#inline
pub fn TinyLfuSketch::sample_size(self : TinyLfuSketch) -> Int32 {
  self.sample_limit
}

///|
/// Returns the current number of recorded increments since the last aging
/// cycle.
#inline
pub fn TinyLfuSketch::add_count(self : TinyLfuSketch) -> Int32 {
  self.size
}

///|
#inline
fn inc_counter64(
  table : FixedArray[UInt64],
  idx : Int32,
  shift : Int32,
) -> Bool {
  let w = table.unsafe_get(idx)
  let mask = 0xFUL << shift
  if (w & mask) != mask {
    table.unsafe_set(idx, w + (1UL << shift))
    true
  } else {
    false
  }
}

///|
/// Records an access for a precomputed 32-bit hash in `O(1)` time (single
/// 32-byte cache block), triggering periodic halving when `add_count()`
/// reaches `sample_size()`.
#inline
pub fn TinyLfuSketch::increment_hash32(
  self : TinyLfuSketch,
  hash : UInt32,
) -> Unit {
  let s = spread32(hash)
  let lanes = (s ^ LANE_SEED) * LANE_SEED
  let base = (s.reinterpret_as_int() & self.block_mask) << 2
  let table = self.table
  let s0 = ((lanes >> 16) & 15U).reinterpret_as_int() << 2
  let s1 = ((lanes >> 20) & 15U).reinterpret_as_int() << 2
  let s2 = ((lanes >> 24) & 15U).reinterpret_as_int() << 2
  let s3 = ((lanes >> 28) & 15U).reinterpret_as_int() << 2
  let a0 = inc_counter64(table, base, s0)
  let a1 = inc_counter64(table, base + 1, s1)
  let a2 = inc_counter64(table, base + 2, s2)
  let a3 = inc_counter64(table, base + 3, s3)
  if a0 || a1 || a2 || a3 {
    let next = self.size + 1
    self.size = next
    if next >= self.sample_limit {
      self.reset_halve()
    }
  }
}

///|
/// Records an access for a precomputed 64-bit hash in `O(1)` time.
#inline
pub fn TinyLfuSketch::increment_hash(
  self : TinyLfuSketch,
  hash : UInt64,
) -> Unit {
  self.increment_hash32((hash ^ (hash >> 32)).to_uint())
}

///|
/// Records an access for `key` in `O(1)` time.
#inline
pub fn[K : Hash] TinyLfuSketch::increment(
  self : TinyLfuSketch,
  key : K,
) -> Unit {
  self.increment_hash32(key.hash().reinterpret_as_uint())
}

///|
/// Estimates the saturated access frequency (`0..=15`) for a precomputed
/// 32-bit hash in `O(1)` time from a single 32-byte cache block.
#inline
pub fn TinyLfuSketch::estimate_hash32(
  self : TinyLfuSketch,
  hash : UInt32,
) -> Int32 {
  let s = spread32(hash)
  let lanes = (s ^ LANE_SEED) * LANE_SEED
  let base = (s.reinterpret_as_int() & self.block_mask) << 2
  let table = self.table
  let s0 = ((lanes >> 16) & 15U).reinterpret_as_int() << 2
  let s1 = ((lanes >> 20) & 15U).reinterpret_as_int() << 2
  let s2 = ((lanes >> 24) & 15U).reinterpret_as_int() << 2
  let s3 = ((lanes >> 28) & 15U).reinterpret_as_int() << 2
  let c0 = ((table.unsafe_get(base) >> s0) & 0xFUL).to_int()
  let c1 = ((table.unsafe_get(base + 1) >> s1) & 0xFUL).to_int()
  let c2 = ((table.unsafe_get(base + 2) >> s2) & 0xFUL).to_int()
  let c3 = ((table.unsafe_get(base + 3) >> s3) & 0xFUL).to_int()
  sketch_min4(c0, c1, c2, c3)
}

///|
/// Estimates the saturated access frequency (`0..=15`) for a precomputed
/// 64-bit hash in `O(1)` time.
#inline
pub fn TinyLfuSketch::estimate_hash(
  self : TinyLfuSketch,
  hash : UInt64,
) -> Int32 {
  self.estimate_hash32((hash ^ (hash >> 32)).to_uint())
}

///|
/// Estimates the saturated access frequency (`0..=15`) for `key` in `O(1)`
/// time.
#inline
pub fn[K : Hash] TinyLfuSketch::estimate(
  self : TinyLfuSketch,
  key : K,
) -> Int32 {
  self.estimate_hash32(key.hash().reinterpret_as_uint())
}

///|
/// Halves all 4-bit counters in place (`c -> c / 2`) using branchless 4×
/// unrolled 64-bit word masking and popcnt-free SWAR odd-counter summation.
pub fn TinyLfuSketch::reset_halve(self : TinyLfuSketch) -> Unit {
  let table = self.table
  let n = table.length()
  let mut odd = 0
  let mut i = 0
  // `n` is a power of two >= 8 (multiple of 4). Summing 4 masked words keeps
  // every 4-bit lane in `0..=4` (no carry across nibbles), so one SWAR
  // byte-fold multiply counts all 64 counters without calling `popcnt`.
  while i < n {
    let w0 = table.unsafe_get(i)
    let w1 = table.unsafe_get(i + 1)
    let w2 = table.unsafe_get(i + 2)
    let w3 = table.unsafe_get(i + 3)
    let acc = (w0 & 0x1111_1111_1111_1111UL) +
      (w1 & 0x1111_1111_1111_1111UL) +
      (w2 & 0x1111_1111_1111_1111UL) +
      (w3 & 0x1111_1111_1111_1111UL)
    let bytes = (acc & 0x0F0F_0F0F_0F0F_0F0FUL) +
      ((acc >> 4) & 0x0F0F_0F0F_0F0F_0F0FUL)
    odd += ((bytes * 0x0101_0101_0101_0101UL) >> 56).to_int()
    table.unsafe_set(i, (w0 >> 1) & 0x7777_7777_7777_7777UL)
    table.unsafe_set(i + 1, (w1 >> 1) & 0x7777_7777_7777_7777UL)
    table.unsafe_set(i + 2, (w2 >> 1) & 0x7777_7777_7777_7777UL)
    table.unsafe_set(i + 3, (w3 >> 1) & 0x7777_7777_7777_7777UL)
    i += 4
  }
  self.size = sketch_halved_size(self.size, odd)
}

///|
/// Resets all counters and the sample count to `0` while retaining allocated
/// table storage.
pub fn TinyLfuSketch::clear(self : TinyLfuSketch) -> Unit {
  self.table.fill(0UL)
  self.size = 0
}

///|
pub impl Default for TinyLfuSketch with fn default() {
  TinyLfuSketch()
}

///|
pub impl Eq for TinyLfuSketch with fn equal(self, other) {
  guard self.block_mask == other.block_mask && self.size == other.size else {
    false
  }
  let n = self.table.length()
  for i in 0..<n {
    guard self.table.unsafe_get(i) == other.table.unsafe_get(i) else {
      return false
    }
  }
  true
}

///|
pub impl @debug.Debug for TinyLfuSketch with fn to_repr(self) {
  @debug.Repr::opaque_(
    "TinyLfuSketch",
    Repr([self.capacity(), self.add_count(), self.sample_size()]),
  )
}
