///|
/// Compact bit set storing bits `0..63` inline in a single `UInt64` with zero
/// heap allocation, spilling transparently to `FixedArray[UInt64]` only when a
/// bit `>= 64` is inserted.
pub struct SmallBitSet {
  priv mut inline_bits : UInt64
  priv mut heap : FixedArray[UInt64]?
}

///|
/// Creates an empty `SmallBitSet` in zero-allocation inline mode.
pub fn SmallBitSet::new() -> SmallBitSet {
  SmallBitSet::{ inline_bits: 0UL, heap: None, }
}

///|
/// Creates an empty `SmallBitSet` pre-sized for at least `bits` positions.
/// Stays inline when `bits <= 64`.
pub fn SmallBitSet::with_capacity(bits : Int32) -> SmallBitSet {
  if bits <= 64 {
    SmallBitSet::new()
  } else {
    let words = (bits + 63) >> 6
    SmallBitSet::{ inline_bits: 0UL, heap: Some(FixedArray::make(words, 0UL)), }
  }
}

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
/// Inserts `bit` into the set. Returns `true` if the bit was not previously set,
/// or `false` if already present or `bit < 0`.
pub fn SmallBitSet::insert(self : SmallBitSet, bit : Int32) -> Bool {
  if bit < 0 {
    return false
  }
  let word = bit >> 6
  let mask = 1UL << (bit & 63)
  if self.heap is None && word == 0 {
    let prev = self.inline_bits
    let next = prev | mask
    self.inline_bits = next
    next != prev
  } else {
    let arr = self.ensure_word(word)
    let prev = arr[word]
    let next = prev | mask
    arr[word] = next
    next != prev
  }
}

///|
/// Removes `bit` from the set. Returns `true` if the bit was previously set.
pub fn SmallBitSet::remove(self : SmallBitSet, bit : Int32) -> Bool {
  if bit < 0 {
    return false
  }
  let word = bit >> 6
  let mask = 1UL << (bit & 63)
  match self.heap {
    None =>
      if word == 0 {
        let prev = self.inline_bits
        let next = prev & mask.lnot()
        self.inline_bits = next
        next != prev
      } else {
        false
      }
    Some(arr) =>
      if word < arr.length() {
        let prev = arr[word]
        let next = prev & mask.lnot()
        arr[word] = next
        next != prev
      } else {
        false
      }
  }
}

///|
/// Returns `true` if `bit` is present in the set.
pub fn SmallBitSet::contains(self : SmallBitSet, bit : Int32) -> Bool {
  if bit < 0 {
    return false
  }
  let word = bit >> 6
  let mask = 1UL << (bit & 63)
  match self.heap {
    None => word == 0 && (self.inline_bits & mask) != 0UL
    Some(arr) => word < arr.length() && (arr[word] & mask) != 0UL
  }
}

///|
/// Toggles `bit` in the set and returns its new membership state (`false` if `bit < 0`).
pub fn SmallBitSet::toggle(self : SmallBitSet, bit : Int32) -> Bool {
  if bit < 0 {
    return false
  }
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
/// Returns the number of set bits in the set.
pub fn SmallBitSet::count_ones(self : SmallBitSet) -> Int32 {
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
/// Returns `true` if no bits are set.
pub fn SmallBitSet::is_empty(self : SmallBitSet) -> Bool {
  match self.heap {
    None => self.inline_bits == 0UL
    Some(arr) => {
      for w in arr {
        if w != 0UL {
          return false
        }
      }
      true
    }
  }
}

///|
/// Returns the smallest set bit `>= from`, or `None` if none exists.
pub fn SmallBitSet::next_one(self : SmallBitSet, from : Int32) -> Int32? {
  let start = if from < 0 { 0 } else { from }
  let start_word = start >> 6
  let start_bit = start & 63
  let first_mask = 0xFFFFFFFFFFFFFFFFUL << start_bit
  match self.heap {
    None => {
      if start_word > 0 {
        return None
      }
      let masked = self.inline_bits & first_mask
      if masked == 0UL {
        None
      } else {
        Some(masked.ctz())
      }
    }
    Some(arr) => {
      if start_word >= arr.length() {
        return None
      }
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
pub fn SmallBitSet::first_one(self : SmallBitSet) -> Int32? {
  self.next_one(0)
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
      if last_nz < 0 {
        return
      }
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

///|
/// Iterates over all set bit indices in ascending order.
pub fn SmallBitSet::iter_ones(self : SmallBitSet) -> Iter[Int32] {
  let mut cursor = 0
  Iter(fn() {
    match self.next_one(cursor) {
      Some(bit) => {
        cursor = bit + 1
        Some(bit)
      }
      None => None
    }
  })
}

///|
/// Collects all set bit indices in ascending order into an `Array[Int]`.
pub fn SmallBitSet::to_array(self : SmallBitSet) -> Array[Int32] {
  self.iter_ones().collect()
}

///|
pub impl Eq for SmallBitSet with fn equal(self, other) {
  let n = if self.word_count() > other.word_count() {
    self.word_count()
  } else {
    other.word_count()
  }
  for i in 0..<n {
    if self.word_at(i) != other.word_at(i) {
      return false
    }
  }
  true
}
