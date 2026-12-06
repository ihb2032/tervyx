// ── Zero-BigInt 32-bit Split SmallBitSet (`js`) ───────────────────────
//
// On `js`, MoonBit lowers `UInt64` operations to heap-allocated `BigInt` calls.
// Splitting the 64-bit inline storage into two signed 32-bit `Int32` halves
// (`lo` for bits `0..31`, `hi` for bits `32..63`) and spilling to
// `FixedArray[Int32]` eliminates every `BigInt` allocation while keeping the
// exact same 64-bit inline threshold (`is_inline()`) and public API.

///|
/// Compact bit set storing bits `0..63` inline with zero heap allocation,
/// spilling transparently only when a bit `>= 64` is inserted.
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
  priv mut lo : Int32
  priv mut hi : Int32
  priv mut heap : FixedArray[Int32]?
}

///|
/// Creates an empty `SmallBitSet` pre-sized for at least `capacity` bits.
///
/// Stays in zero-allocation inline mode when `capacity <= 64`.
pub fn SmallBitSet::SmallBitSet(capacity~ : Int32 = 0) -> SmallBitSet {
  let words64 = bitset_words_for(capacity)
  if words64 == 0 {
    SmallBitSet::{ lo: 0, hi: 0, heap: None, }
  } else {
    SmallBitSet::{ lo: 0, hi: 0, heap: Some(FixedArray::make(words64 * 2, 0)), }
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
) -> FixedArray[Int32] {
  match self.heap {
    Some(arr) =>
      if word < arr.length() {
        arr
      } else {
        let mut new_len = arr.length() * 2
        while new_len <= word {
          new_len *= 2
        }
        let next = FixedArray::make(new_len, 0)
        arr.blit_to(next, len=arr.length())
        self.heap = Some(next)
        next
      }
    None => {
      let mut new_len = 4
      while new_len <= word {
        new_len *= 2
      }
      let next = FixedArray::make(new_len, 0)
      next.unsafe_set(0, self.lo)
      next.unsafe_set(1, self.hi)
      self.lo = 0
      self.hi = 0
      self.heap = Some(next)
      next
    }
  }
}

///|
fn SmallBitSet::word_count(self : SmallBitSet) -> Int32 {
  match self.heap {
    None => 2
    Some(arr) => arr.length()
  }
}

///|
fn SmallBitSet::word_at(self : SmallBitSet, w : Int32) -> Int32 {
  match self.heap {
    None => if w == 0 { self.lo } else if w == 1 { self.hi } else { 0 }
    Some(arr) => if w < arr.length() { arr.unsafe_get(w) } else { 0 }
  }
}

// ── Membership & Bit Operations ───────────────────────────────────────

///|
/// Inserts `bit` into the set in `O(1)` amortized time.
/// Returns `true` if the bit was not previously set, or `false` if already
/// present or `bit < 0`.
pub fn SmallBitSet::insert(self : SmallBitSet, bit : Int32) -> Bool {
  if bit >= 0 && bit < 64 && self.heap is None {
    if bit < 32 {
      let prev = self.lo
      let next = prev | (1 << bit)
      self.lo = next
      next != prev
    } else {
      let prev = self.hi
      let next = prev | (1 << (bit - 32))
      self.hi = next
      next != prev
    }
  } else {
    guard bit >= 0 else { false }
    let word = bit >> 5
    let arr = self.ensure_word(word)
    let prev = arr.unsafe_get(word)
    let next = prev | (1 << (bit & 31))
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
      if bit < 32 {
        let prev = self.lo
        let next = prev & (1 << bit).lnot()
        self.lo = next
        next != prev
      } else if bit < 64 {
        let prev = self.hi
        let next = prev & (1 << (bit - 32)).lnot()
        self.hi = next
        next != prev
      } else {
        false
      }
    Some(arr) => {
      let word = bit >> 5
      if word < arr.length() {
        let prev = arr.unsafe_get(word)
        let next = prev & (1 << (bit & 31)).lnot()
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
    None =>
      if bit < 32 {
        (self.lo & (1 << bit)) != 0
      } else if bit < 64 {
        (self.hi & (1 << (bit - 32))) != 0
      } else {
        false
      }
    Some(arr) => {
      let word = bit >> 5
      word < arr.length() && (arr.unsafe_get(word) & (1 << (bit & 31))) != 0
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
  self.lo = 0
  self.hi = 0
  self.heap = None
}

///|
/// Returns the number of set bits in the set (`O(words)`).
pub fn SmallBitSet::length(self : SmallBitSet) -> Int32 {
  match self.heap {
    None => self.lo.popcnt() + self.hi.popcnt()
    Some(arr) => {
      let mut total = 0
      for i in 0..<arr.length() {
        total += arr.unsafe_get(i).popcnt()
      }
      total
    }
  }
}

///|
/// Returns `true` if no bits are set (`O(words)`).
pub fn SmallBitSet::is_empty(self : SmallBitSet) -> Bool {
  match self.heap {
    None => (self.lo | self.hi) == 0
    Some(arr) => {
      for i in 0..<arr.length() {
        guard arr.unsafe_get(i) == 0 else { return false }
      }
      true
    }
  }
}

///|
/// Returns the smallest set bit `>= from`, or `None` if none exists.
pub fn SmallBitSet::next_one(self : SmallBitSet, from : Int32) -> Int32? {
  let start = clamp_nonneg(from)
  let (w64, b64) = bitset_addr(start)
  match self.heap {
    None => {
      guard w64 == 0 else { None }
      if b64 < 32 {
        let m0 = self.lo & (-1 << b64)
        if m0 != 0 {
          Some(m0.ctz())
        } else if self.hi != 0 {
          Some(32 + self.hi.ctz())
        } else {
          None
        }
      } else {
        let m1 = self.hi & (-1 << (b64 - 32))
        if m1 != 0 {
          Some(32 + m1.ctz())
        } else {
          None
        }
      }
    }
    Some(arr) => {
      let start_word = (w64 << 1) + (b64 >> 5)
      let start_bit = b64 & 31
      guard start_word < arr.length() else { None }
      let first = arr.unsafe_get(start_word) & (-1 << start_bit)
      if first != 0 {
        return Some((start_word << 5) + first.ctz())
      }
      for w in (start_word + 1)..<arr.length() {
        let word = arr.unsafe_get(w)
        if word != 0 {
          return Some((w << 5) + word.ctz())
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
    (None, None) => {
      self.lo = self.lo | other.lo
      self.hi = self.hi | other.hi
    }
    (Some(a), None) => {
      a.unsafe_set(0, a.unsafe_get(0) | other.lo)
      a.unsafe_set(1, a.unsafe_get(1) | other.hi)
    }
    (_, Some(b)) => {
      let mut last_nz = -1
      for i in 0..<b.length() {
        if b.unsafe_get(i) != 0 {
          last_nz = i
        }
      }
      guard last_nz >= 0 else { () }
      if last_nz <= 1 && self.heap is None {
        self.lo = self.lo | b.unsafe_get(0)
        if last_nz == 1 {
          self.hi = self.hi | b.unsafe_get(1)
        }
      } else {
        let a = self.ensure_word(last_nz)
        for i in 0..<=last_nz {
          a.unsafe_set(i, a.unsafe_get(i) | b.unsafe_get(i))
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
    None => {
      self.lo = self.lo & other.word_at(0)
      self.hi = self.hi & other.word_at(1)
    }
    Some(a) =>
      for i in 0..<a.length() {
        a.unsafe_set(i, a.unsafe_get(i) & other.word_at(i))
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
    None => {
      self.lo = self.lo & other.word_at(0).lnot()
      self.hi = self.hi & other.word_at(1).lnot()
    }
    Some(a) => {
      let limit = if a.length() < other.word_count() {
        a.length()
      } else {
        other.word_count()
      }
      for i in 0..<limit {
        a.unsafe_set(i, a.unsafe_get(i) & other.word_at(i).lnot())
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
      let mut w0 = self.lo
      while w0 != 0 {
        dst.push(w0.ctz())
        w0 = w0 & (w0 - 1)
      }
      let mut w1 = self.hi
      while w1 != 0 {
        dst.push(32 + w1.ctz())
        w1 = w1 & (w1 - 1)
      }
    }
    Some(arr) =>
      for idx in 0..<arr.length() {
        let mut w = arr.unsafe_get(idx)
        let base = idx << 5
        while w != 0 {
          dst.push(base + w.ctz())
          w = w & (w - 1)
        }
      }
  }
}

///|
/// Collects all set bit indices in ascending order into an `Array[Int32]`.
pub fn SmallBitSet::to_array(self : SmallBitSet) -> Array[Int32] {
  let out : Array[Int32] = Array(capacity=self.length())
  self.append_to(out)
  out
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
