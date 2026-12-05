// ── SwissTable Load-Factor & Probe-Termination Kernels ────────────────

///|
/// Computes the 7/8 SwissTable max load for `cap >= 16`.
///
/// Formally proved to satisfy `0 < result < cap`, guaranteeing at least one
/// `CTRL_EMPTY` slot in every table so open-addressing probe loops always
/// terminate.
pub fn swiss_max_load(
  cap : Int32,
) -> Int32 where {
  proof_require: cap >= 16,
  proof_ensure: res => swiss_max_load_ok(cap, res),
} {
  cap - cap / 8
}

///|
fn swiss_grow_cap(
  cap : Int32,
  min_entries : Int32,
) -> Int32 where {
  proof_require: cap >= 16,
  proof_require: min_entries > 0,
  proof_decrease: swiss_grow_measure(cap, min_entries),
  proof_ensure: res => next_pow2_cap_ok(min_entries, res),
} {
  if swiss_max_load(cap) >= min_entries {
    cap
  } else {
    swiss_grow_cap(cap * 2, min_entries)
  }
}

///|
/// Computes the smallest power-of-two capacity `>= 16` whose 7/8 load accommodates
/// `min_entries` (or `0` when `min_entries <= 0`).
pub fn swiss_next_pow2_cap(
  min_entries : Int32,
) -> Int32 where {
  proof_ensure: res => next_pow2_cap_ok(min_entries, res),
} {
  if min_entries <= 0 {
    0
  } else {
    swiss_grow_cap(16, min_entries)
  }
}

// ── Ordered Prefix Binary Search Kernels ──────────────────────────────

///|
/// Formally verified `lower_bound` on sorted prefix `xs[0..<len]`: returns the
/// smallest index `i` in `0..=len` such that `xs[i] >= key` (or `len`).
pub fn[T : Compare] lower_bound_prefix(
  xs : FixedArray[T],
  len : Int32,
  key : T,
) -> Int32 where {
  proof_require: sorted_prefix(xs, len),
  proof_ensure: res => lower_bound_ok(xs, len, key, res),
} {
  for lo = 0, hi = len; lo < hi; {
    let mid = lo + (hi - lo) / 2
    if xs[mid] < key {
      proof_assert ∀ idx : Int32, 0 <= idx && idx < mid + 1 → xs[idx] < key
      continue mid + 1, hi
    } else {
      proof_assert ∀ idx : Int32, mid <= idx && idx < len → key <= xs[idx]
      continue lo, mid
    }
  } nobreak {
    lo
  } where {
    proof_invariant: 0 <= lo,
    proof_invariant: lo <= hi,
    proof_invariant: hi <= len,
    proof_invariant: ∀ idx : Int32, 0 <= idx && idx < lo → xs[idx] < key,
    proof_invariant: ∀ idx : Int32, hi <= idx && idx < len → key <= xs[idx],
    proof_yield: res => lower_bound_ok(xs, len, key, res),
  }
}

///|
/// Formally verified `upper_bound` on sorted prefix `xs[0..<len]`: returns the
/// smallest index `i` in `0..=len` such that `xs[i] > key` (or `len`).
pub fn[T : Compare] upper_bound_prefix(
  xs : FixedArray[T],
  len : Int32,
  key : T,
) -> Int32 where {
  proof_require: sorted_prefix(xs, len),
  proof_ensure: res => upper_bound_ok(xs, len, key, res),
} {
  for lo = 0, hi = len; lo < hi; {
    let mid = lo + (hi - lo) / 2
    if xs[mid] <= key {
      proof_assert ∀ idx : Int32, 0 <= idx && idx < mid + 1 → xs[idx] <= key
      continue mid + 1, hi
    } else {
      proof_assert ∀ idx : Int32, mid <= idx && idx < len → key < xs[idx]
      continue lo, mid
    }
  } nobreak {
    lo
  } where {
    proof_invariant: 0 <= lo,
    proof_invariant: lo <= hi,
    proof_invariant: hi <= len,
    proof_invariant: ∀ idx : Int32, 0 <= idx && idx < lo → xs[idx] <= key,
    proof_invariant: ∀ idx : Int32, hi <= idx && idx < len → key < xs[idx],
    proof_yield: res => upper_bound_ok(xs, len, key, res),
  }
}

///|
/// Formally verified B-Tree node binary search on strictly sorted prefix
/// `xs[0..<len]`: returns `(true, idx)` if `xs[idx] == key`, or `(false, idx)`
/// where `idx` is the unique child routing slot satisfying INV3.
pub fn[T : Compare] btree_search_prefix(
  xs : FixedArray[T],
  len : Int32,
  key : T,
) -> (Bool, Int32) where {
  proof_require: strictly_sorted_prefix(xs, len),
  proof_ensure: res => btree_search_ok(xs, len, key, res),
} {
  for lo = 0, hi = len; lo < hi; {
    let mid = lo + (hi - lo) / 2
    if xs[mid] < key {
      proof_assert ∀ idx : Int32, 0 <= idx && idx < mid + 1 → xs[idx] < key
      continue mid + 1, hi
    } else if key < xs[mid] {
      proof_assert ∀ idx : Int32, mid <= idx && idx < len → key < xs[idx]
      continue lo, mid
    } else {
      proof_assert xs[mid] == key
      break (true, mid)
    }
  } nobreak {
    (false, lo)
  } where {
    proof_invariant: 0 <= lo,
    proof_invariant: lo <= hi,
    proof_invariant: hi <= len,
    proof_invariant: ∀ idx : Int32, 0 <= idx && idx < lo → xs[idx] < key,
    proof_invariant: ∀ idx : Int32, hi <= idx && idx < len → key < xs[idx],
    proof_yield: res => btree_search_ok(xs, len, key, res),
  }
}

// ── Generational Arena (SlotMap) ABA Safety Kernels ───────────────────

///|
/// Advances a live odd generation to the next even free generation.
pub fn gen_retire(
  live_ver : Int32,
) -> Int32 where {
  proof_require: gen_is_live(live_ver),
  proof_ensure: free_ver => gen_is_free(free_ver) && free_ver > live_ver,
} {
  live_ver + 1
}

///|
/// Advances a free even generation to the next odd live generation.
/// Combined with `gen_retire`, proves that reusing a freed slot strictly
/// increases its version (`old_live < new_live`) and never matches `0` (null),
/// ruling out ABA aliasing.
pub fn gen_reuse(
  free_ver : Int32,
) -> Int32 where {
  proof_require: gen_is_free(free_ver),
  proof_ensure: live_ver => gen_is_live(live_ver) && live_ver > free_ver,
} {
  free_ver + 1
}

// ── SmallBitSet & Capacity Kernels ────────────────────────────────────

///|
/// Clamps a requested capacity to be non-negative (`>= 0`).
pub fn clamp_nonneg(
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
/// Computes the number of 64-bit heap words needed for `capacity` bits (`0`
/// when `capacity <= 64` so `SmallBitSet` stays inline).
pub fn bitset_words_for(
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
/// Decomposes a non-negative bit index into `(word_index, bit_offset)` with
/// proved `0 <= bit_offset < 64` and `word_index * 64 + bit_offset == bit`.
pub fn bitset_addr(
  bit : Int32,
) -> (Int32, Int32) where {
  proof_require: bit >= 0,
  proof_ensure: res => bitset_addr_ok(bit, res),
} {
  (bit / 64, bit % 64)
}

// ── B-Tree Split & Merge Balance Kernels ──────────────────────────────

///|
/// Computes the left/right key counts after splitting an overfull B-Tree node
/// (`max_keys + 1` keys) around median index `min_keys`, proving both halves
/// satisfy INV2 (`min_keys <= count <= max_keys`).
pub fn btree_split_counts(
  min_keys : Int32,
  max_keys : Int32,
) -> (Int32, Int32) where {
  proof_require: min_keys >= 1,
  proof_require: max_keys == min_keys * 2 + 1,
  proof_ensure: res => btree_split_ok(min_keys, max_keys, res),
} {
  let left = min_keys
  let right = max_keys - min_keys
  (left, right)
}

///|
/// Computes the merged key count when merging an underfull child (`min_keys - 1`
/// keys), a parent separator (`1` key), and a minimal sibling (`min_keys` keys),
/// proving the merged node never overflows INV2 (`min_keys <= merged <= max_keys`).
pub fn btree_merge_count(
  min_keys : Int32,
  max_keys : Int32,
) -> Int32 where {
  proof_require: min_keys >= 1,
  proof_require: max_keys == min_keys * 2 + 1,
  proof_ensure: merged => btree_merge_ok(min_keys, max_keys, merged),
} {
  min_keys - 1 + 1 + min_keys
}

// ── BytesView Scanning Kernels ────────────────────────────────────────

///|
/// Formally verified forward single-byte scan over `BytesView`: proves both
/// minimality (no earlier match) and completeness (`None` iff absent).
pub fn find_byte_verified(
  haystack : BytesView,
  needle : Byte,
) -> Int32? where {
  proof_ensure: res => find_byte_ok(haystack, needle, res),
} {
  let len = haystack.length()
  for i = 0; i < len; {
    if haystack[i] == needle {
      break Some(i)
    }
    continue i + 1
  } nobreak {
    None
  } where {
    proof_invariant: 0 <= i,
    proof_invariant: i <= len,
    proof_invariant: ∀ k : Int32, 0 <= k && k < i → haystack[k] != needle,
    proof_yield: res => find_byte_ok(haystack, needle, res),
  }
}

///|
/// Formally verified reverse single-byte scan over `BytesView`: proves both
/// maximality (no later match) and completeness (`None` iff absent).
pub fn rfind_byte_verified(
  haystack : BytesView,
  needle : Byte,
) -> Int32? where {
  proof_ensure: res => rfind_byte_ok(haystack, needle, res),
} {
  let len = haystack.length()
  for step = 0; step < len; {
    let idx = len - 1 - step
    if haystack[idx] == needle {
      break Some(idx)
    }
    continue step + 1
  } nobreak {
    None
  } where {
    proof_invariant: 0 <= step,
    proof_invariant: step <= len,
    proof_invariant: ∀ k : Int32,
      len - step <= k && k < len → haystack[k] != needle,
    proof_yield: res => rfind_byte_ok(haystack, needle, res),
  }
}

///|
/// Formally verified forward 2-byte scan over `BytesView`.
pub fn find_byte2_verified(
  haystack : BytesView,
  b1 : Byte,
  b2 : Byte,
) -> Int32? where {
  proof_ensure: res => find_byte2_ok(haystack, b1, b2, res),
} {
  let len = haystack.length()
  for i = 0; i < len; {
    let c = haystack[i]
    if c == b1 || c == b2 {
      break Some(i)
    }
    continue i + 1
  } nobreak {
    None
  } where {
    proof_invariant: 0 <= i,
    proof_invariant: i <= len,
    proof_invariant: ∀ k : Int32,
      0 <= k && k < i → haystack[k] != b1 && haystack[k] != b2,
    proof_yield: res => find_byte2_ok(haystack, b1, b2, res),
  }
}

///|
/// Formally verified forward 3-byte scan over `BytesView`.
pub fn find_byte3_verified(
  haystack : BytesView,
  b1 : Byte,
  b2 : Byte,
  b3 : Byte,
) -> Int32? where {
  proof_ensure: res => find_byte3_ok(haystack, b1, b2, b3, res),
} {
  let len = haystack.length()
  for i = 0; i < len; {
    let c = haystack[i]
    if c == b1 || c == b2 || c == b3 {
      break Some(i)
    }
    continue i + 1
  } nobreak {
    None
  } where {
    proof_invariant: 0 <= i,
    proof_invariant: i <= len,
    proof_invariant: ∀ k : Int32,
      0 <= k && k < i →
      haystack[k] != b1 && haystack[k] != b2 && haystack[k] != b3,
    proof_yield: res => find_byte3_ok(haystack, b1, b2, b3, res),
  }
}

///|
/// Formally verified byte-range equality check used by `memscan::find_bytes`.
pub fn bytes_match_range_verified(
  haystack : BytesView,
  pos : Int32,
  needle : BytesView,
  start : Int32,
  stop : Int32,
) -> Bool where {
  proof_require: 0 <= start,
  proof_require: start <= stop,
  proof_require: stop <= needle.length(),
  proof_require: 0 <= pos,
  proof_require: pos + stop <= haystack.length(),
  proof_ensure: res => {
    bytes_match_range_ok(haystack, pos, needle, start, stop, res)
  },
} {
  for j = start; j < stop; {
    if haystack[pos + j] != needle[j] {
      break false
    }
    continue j + 1
  } nobreak {
    true
  } where {
    proof_invariant: start <= j,
    proof_invariant: j <= stop,
    proof_invariant: ∀ k : Int32,
      start <= k && k < j → haystack[pos + k] == needle[k],
    proof_yield: res => {
      bytes_match_range_ok(haystack, pos, needle, start, stop, res)
    },
  }
}

///|
/// Formally verified ASCII check over `BytesView`: returns `true` iff every
/// byte is strictly below `0x80`.
pub fn is_valid_ascii_verified(
  haystack : BytesView,
) -> Bool where {
  proof_ensure: res => is_valid_ascii_ok(haystack, res),
} {
  let len = haystack.length()
  for i = 0; i < len; {
    if haystack[i] >= b'\x80' {
      break false
    }
    continue i + 1
  } nobreak {
    true
  } where {
    proof_invariant: 0 <= i,
    proof_invariant: i <= len,
    proof_invariant: ∀ k : Int32, 0 <= k && k < i → haystack[k] < b'\x80',
    proof_yield: res => is_valid_ascii_ok(haystack, res),
  }
}
