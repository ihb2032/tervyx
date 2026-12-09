// Formally verified bit-addressing and capacity helpers plus shared
// backend-independent `SmallBitSet` methods.

///|
const BITSET_MAX_WORDS : Int32 = 1073741824

///|
fn bitset_words_for(
  capacity : Int32,
) -> Int32 where {
  proof_require: capacity <= 2147483647,
  proof_ensure: words => bitset_words_ok(capacity, words),
} {
  if capacity <= 64 {
    0
  } else {
    let words = (capacity - 1) / 64 + 1
    proof_assert words >= 2
    words
  }
}

///|
#inline
fn bitset_addr(
  bit : Int32,
) -> (Int32, Int32) where {
  proof_require: bit >= 0,
  proof_ensure: res => bitset_addr_ok(bit, res),
} {
  (bit / 64, bit % 64)
}

///|
fn bitset_grow_len(
  cur_len : Int32,
  word : Int32,
) -> Int32 where {
  proof_require: cur_len >= 2 && cur_len <= BITSET_MAX_WORDS,
  proof_require: word >= cur_len && word < BITSET_MAX_WORDS,
  proof_ensure: res => bitset_grow_len_ok(cur_len, word, res),
} {
  let limit = word + 1
  for cap = cur_len; cap < limit; {
    let next = if cap >= BITSET_MAX_WORDS / 2 {
      BITSET_MAX_WORDS
    } else {
      cap * 2
    }
    proof_assert next > cap
    continue next
  } nobreak {
    cap
  } where {
    proof_invariant: cur_len <= cap && cap <= BITSET_MAX_WORDS,
    proof_yield: res => bitset_grow_len_ok(cur_len, word, res),
  }
}

///|
/// Returns `true` if storage is currently inline (no heap backing array).
#inline
pub fn SmallBitSet::is_inline(self : SmallBitSet) -> Bool {
  self.heap is None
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
/// Returns the smallest set bit, or `None` if empty.
pub fn SmallBitSet::min(self : SmallBitSet) -> Int32? {
  self.next_one(0)
}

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
/// Collects all set bit indices in ascending order into an `Array[Int32]`.
pub fn SmallBitSet::to_array(self : SmallBitSet) -> Array[Int32] {
  let out : Array[Int32] = Array(capacity=self.length())
  self.append_to(out)
  out
}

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
