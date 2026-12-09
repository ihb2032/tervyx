// Backend-independent `TinyLfuSketch` accessors, generic hash adapters, and
// trait implementations shared by the 64-bit (`wasm`, `wasm-gc`, `native`) and
// zero-BigInt 32-bit (`js`) storage backends.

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
/// Records an access for `key` in `O(1)` time.
#inline
pub fn[K : Hash] TinyLfuSketch::increment(
  self : TinyLfuSketch,
  key : K,
) -> Unit {
  self.increment_hash32(key.hash().reinterpret_as_uint())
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
