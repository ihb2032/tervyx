// ── Types & Construction ──────────────────────────────────────────────

///|
/// Compact bit set storing bits `0..63` inline in a single `UInt64` with zero
/// heap allocation, spilling transparently to `FixedArray[UInt64]` only when a
/// bit `>= 64` is inserted.
///
/// # Example
/// ```mbt check
/// test {
///   let bs = @small_vec.SmallBitSet()
///   assert_true(bs.insert(3))
///   assert_true(bs.insert(42))
///   assert_true(bs.is_inline())
///   debug_inspect(bs, content="<SmallBitSet: [3, 42]>")
/// }
/// ```
pub struct SmallBitSet {
  priv mut inline_bits : UInt64
  priv mut heap : FixedArray[UInt64]?
}

///|
fn clamp_nonneg(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: res => res >= 0 && (capacity >= 0 → res == capacity),
} {
  if capacity < 0 {
    0
  } else {
    capacity
  }
}

///|
fn bitset_words_for(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: words => bitset_words_ok(capacity, words),
} {
  if capacity <= 64 {
    0
  } else {
    (capacity + 63) / 64
  }
}

///|
fn bitset_addr(
  bit : Int32,
) -> (Int32, Int32) where {
  proof_require: bit >= 0,
  proof_ensure: res => bitset_addr_ok(bit, res),
} {
  (bit / 64, bit % 64)
}

///|
/// Creates an empty `SmallBitSet` pre-sized for at least `capacity` bits.
///
/// Stays in zero-allocation inline mode when `capacity <= 64`.
pub fn SmallBitSet::SmallBitSet(capacity~ : Int32 = 0) -> SmallBitSet {
  let words = bitset_words_for(capacity)
  if words == 0 {
    SmallBitSet::{ inline_bits: 0UL, heap: None, }
  } else {
    SmallBitSet::{ inline_bits: 0UL, heap: Some(FixedArray::make(words, 0UL)), }
  }
}

// ── Inspection & Word Helpers ─────────────────────────────────────────

///|
/// Returns `true` if storage is currently inline (no heap backing array).
pub fn SmallBitSet::is_inline(self : SmallBitSet) -> Bool {
  self.heap is None
}

///|
fn SmallBitSet::ensure_word(
  self : SmallBitSet,
  word : Int32,
) -> FixedArray[UInt64] {
  match self.heap {
    Some(arr) =>
      if word < arr.length() {
        arr
      } else {
        let mut new_len = arr.length() * 2
        while new_len <= word {
          new_len *= 2
        }
        let next = FixedArray::make(new_len, 0UL)
        arr.blit_to(next, len=arr.length())
        self.heap = Some(next)
        next
      }
    None => {
      let mut new_len = 2
      while new_len <= word {
        new_len *= 2
      }
      let next = FixedArray::make(new_len, 0UL)
      next[0] = self.inline_bits
      self.inline_bits = 0UL
      self.heap = Some(next)
      next
    }
  }
}

///|
fn SmallBitSet::word_count(self : SmallBitSet) -> Int32 {
  match self.heap {
    None => 1
    Some(arr) => arr.length()
  }
}

///|
fn SmallBitSet::word_at(self : SmallBitSet, w : Int32) -> UInt64 {
  match self.heap {
    None => if w == 0 { self.inline_bits } else { 0UL }
    Some(arr) => if w < arr.length() { arr[w] } else { 0UL }
  }
}

// ── Membership & Bit Operations ───────────────────────────────────────

///|
/// Inserts `bit` into the set in `O(1)` amortized time.
/// Returns `true` if the bit was not previously set, or `false` if already
/// present or `bit < 0`.
pub fn SmallBitSet::insert(self : SmallBitSet, bit : Int32) -> Bool {
  guard bit >= 0 else { false }
  if bit < 64 && self.heap is None {
    let prev = self.inline_bits
    let next = prev | (1UL << bit)
    self.inline_bits = next
    next != prev
  } else {
    let word = bit >> 6
    let arr = self.ensure_word(word)
    let prev = arr.unsafe_get(word)
    let next = prev | (1UL << (bit & 63))
    arr.unsafe_set(word, next)
    next != prev
  }
}

///|
/// Removes `bit` from the set in `O(1)` time. Returns `true` if the bit was
/// previously set.
pub fn SmallBitSet::remove(self : SmallBitSet, bit : Int32) -> Bool {
  guard bit >= 0 else { false }
  match self.heap {
    None =>
      if bit < 64 {
        let prev = self.inline_bits
        let next = prev & (1UL << bit).lnot()
        self.inline_bits = next
        next != prev
      } else {
        false
      }
    Some(arr) => {
      let word = bit >> 6
      if word < arr.length() {
        let prev = arr.unsafe_get(word)
        let next = prev & (1UL << (bit & 63)).lnot()
        arr.unsafe_set(word, next)
        next != prev
      } else {
        false
      }
    }
  }
}

///|
/// Returns `true` if `bit` is present in the set in `O(1)` time.
pub fn SmallBitSet::contains(self : SmallBitSet, bit : Int32) -> Bool {
  guard bit >= 0 else { false }
  match self.heap {
    None => bit < 64 && (self.inline_bits & (1UL << bit)) != 0UL
    Some(arr) => {
      let word = bit >> 6
      word < arr.length() && (arr.unsafe_get(word) & (1UL << (bit & 63))) != 0UL
    }
  }
}

///|
/// Toggles `bit` in the set and returns its new membership state (`false` if
/// `bit < 0`).
pub fn SmallBitSet::toggle(self : SmallBitSet, bit : Int32) -> Bool {
  guard bit >= 0 else { false }
  if self.contains(bit) {
    ignore(self.remove(bit))
    false
  } else {
    ignore(self.insert(bit))
    true
  }
}

///|
/// Clears all bits and resets storage back to zero-allocation inline mode.
pub fn SmallBitSet::clear(self : SmallBitSet) -> Unit {
  self.inline_bits = 0UL
  self.heap = None
}

///|
/// Returns the number of set bits in the set (`O(words)`).
pub fn SmallBitSet::length(self : SmallBitSet) -> Int32 {
  match self.heap {
    None => self.inline_bits.popcnt()
    Some(arr) => {
      let mut total = 0
      for w in arr {
        total += w.popcnt()
      }
      total
    }
  }
}

///|
/// Returns `true` if no bits are set (`O(words)`).
pub fn SmallBitSet::is_empty(self : SmallBitSet) -> Bool {
  match self.heap {
    None => self.inline_bits == 0UL
    Some(arr) => {
      for w in arr {
        guard w == 0UL else { return false }
      }
      true
    }
  }
}

///|
/// Returns the smallest set bit `>= from`, or `None` if none exists.
pub fn SmallBitSet::next_one(self : SmallBitSet, from : Int32) -> Int32? {
  let start = clamp_nonneg(from)
  let (start_word, start_bit) = bitset_addr(start)
  let first_mask = 0xFFFFFFFFFFFFFFFFUL << start_bit
  match self.heap {
    None => {
      guard start_word == 0 else { None }
      let masked = self.inline_bits & first_mask
      if masked == 0UL {
        None
      } else {
        Some(masked.ctz())
      }
    }
    Some(arr) => {
      guard start_word < arr.length() else { None }
      let first = arr[start_word] & first_mask
      if first != 0UL {
        return Some((start_word << 6) + first.ctz())
      }
      for w in (start_word + 1)..<arr.length() {
        let word = arr[w]
        if word != 0UL {
          return Some((w << 6) + word.ctz())
        }
      }
      None
    }
  }
}

///|
/// Returns the smallest set bit, or `None` if empty.
pub fn SmallBitSet::min(self : SmallBitSet) -> Int32? {
  self.next_one(0)
}

// ── Set Algebra ───────────────────────────────────────────────────────

///|
/// Mutates `self` to hold the union (`self |= other`).
pub fn SmallBitSet::union_with(self : SmallBitSet, other : SmallBitSet) -> Unit {
  match (self.heap, other.heap) {
    (None, None) => self.inline_bits = self.inline_bits | other.inline_bits
    (Some(a), None) => a[0] = a[0] | other.inline_bits
    (_, Some(b)) => {
      let mut last_nz = -1
      for i in 0..<b.length() {
        if b[i] != 0UL {
          last_nz = i
        }
      }
      guard last_nz >= 0 else { () }
      if last_nz == 0 && self.heap is None {
        self.inline_bits = self.inline_bits | b[0]
      } else {
        let a = self.ensure_word(last_nz)
        for i in 0..<=last_nz {
          a[i] = a[i] | b[i]
        }
      }
    }
  }
}

///|
/// Mutates `self` to hold the intersection (`self &= other`).
pub fn SmallBitSet::intersect_with(
  self : SmallBitSet,
  other : SmallBitSet,
) -> Unit {
  match self.heap {
    None => self.inline_bits = self.inline_bits & other.word_at(0)
    Some(a) =>
      for i in 0..<a.length() {
        a[i] = a[i] & other.word_at(i)
      }
  }
}

///|
/// Mutates `self` to remove all bits present in `other` (`self &= ~other`).
pub fn SmallBitSet::difference_with(
  self : SmallBitSet,
  other : SmallBitSet,
) -> Unit {
  match self.heap {
    None => self.inline_bits = self.inline_bits & other.word_at(0).lnot()
    Some(a) => {
      let limit = if a.length() < other.word_count() {
        a.length()
      } else {
        other.word_count()
      }
      for i in 0..<limit {
        a[i] = a[i] & other.word_at(i).lnot()
      }
    }
  }
}

// ── Iteration & Conversion ────────────────────────────────────────────

///|
/// Iterates over all set bit indices in ascending order.
pub fn SmallBitSet::iter(self : SmallBitSet) -> Iter[Int32] {
  let mut cursor = 0
  Iter(
    fn() {
      match self.next_one(cursor) {
        Some(bit) => {
          cursor = bit + 1
          Some(bit)
        }
        None => None
      }
    },
    size_hint=self.length(),
  )
}

///|
/// Appends all set bit indices in ascending order into `dst` using word-level
/// `ctz` bit-clearing (Go-style caller-buffer reuse, zero intermediate array).
pub fn SmallBitSet::append_to(self : SmallBitSet, dst : Array[Int32]) -> Unit {
  match self.heap {
    None => {
      let mut w = self.inline_bits
      while w != 0UL {
        dst.push(w.ctz())
        w = w & (w - 1UL)
      }
    }
    Some(arr) =>
      for idx in 0..<arr.length() {
        let mut w = arr[idx]
        let base = idx << 6
        while w != 0UL {
          dst.push(base + w.ctz())
          w = w & (w - 1UL)
        }
      }
  }
}

///|
/// Collects all set bit indices in ascending order into an `Array[Int32]`.
pub fn SmallBitSet::to_array(self : SmallBitSet) -> Array[Int32] {
  self.iter().collect()
}

// ── Trait Implementations ─────────────────────────────────────────────

///|
pub impl Default for SmallBitSet with fn default() {
  SmallBitSet()
}

///|
pub impl Eq for SmallBitSet with fn equal(self, other) {
  let n = if self.word_count() > other.word_count() {
    self.word_count()
  } else {
    other.word_count()
  }
  for i in 0..<n {
    guard self.word_at(i) == other.word_at(i) else { return false }
  }
  true
}

///|
pub impl @debug.Debug for SmallBitSet with fn to_repr(self) {
  @debug.Repr::opaque_("SmallBitSet", Repr(self.to_array()))
}
