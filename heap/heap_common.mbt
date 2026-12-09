// Formally verified 4-ary heap index arithmetic, capacity growth, and
// `UninitializedArray` slot helpers shared across `DaryHeap`, `IndexedHeap`,
// and `TopK`.

///|
#inline
fn[T] UninitializedArray::unsafe_get(
  self : UninitializedArray[T],
  index : Int32,
) -> T = "%fixedarray.unsafe_get"

///|
#inline
fn[T] UninitializedArray::unsafe_set(
  self : UninitializedArray[T],
  index : Int32,
  value : T,
) -> Unit = "%fixedarray.unsafe_set"

///|
/// Maximum supported heap capacity (`2^28`), keeping `first_child + 4` free of
/// signed 32-bit overflow when `i <= (len - 2) / 4 <= 67108863`.
const HEAP_MAX_CAP : Int32 = 268435456

///|
/// Returns the parent index `(i - 1) / 4` of non-root node `i >= 1` in a
/// 4-ary heap, proving `0 <= p < i`.
#inline
fn dary4_parent(
  i : Int32,
) -> Int32 where {
  proof_require: i >= 1,
  proof_require: i <= 268435456,
  proof_ensure: p => dary4_parent_ok(i, p),
} {
  (i - 1) / 4
}

///|
/// Returns the first child index `i * 4 + 1` of node `i` in a 4-ary heap,
/// proving the exact 4-way parent-child bijection for siblings `0..4`.
#inline
fn dary4_first_child(
  i : Int32,
) -> Int32 where {
  proof_require: 0 <= i && i <= 67108863,
  proof_ensure: first => dary4_first_child_ok(i, first),
} {
  i * 4 + 1
}

///|
/// Computes the exclusive upper bound `min(first + 4, len)` for iterating over
/// a node's children in a 4-ary heap.
#inline
fn dary4_child_end(
  first : Int32,
  len : Int32,
) -> Int32 where {
  proof_require: 0 <= first && first <= len,
  proof_require: len <= 268435456,
  proof_ensure: hi => dary4_child_end_ok(first, len, hi),
} {
  if first + 4 < len {
    first + 4
  } else {
    len
  }
}

///|
/// Computes the next backing buffer capacity (`>= max(8, cur_cap, min_needed)`,
/// doubling when safe without signed 32-bit overflow).
fn heap_next_cap(
  cur_cap : Int32,
  min_needed : Int32,
) -> Int32 where {
  proof_require: 0 <= cur_cap && cur_cap <= 268435456,
  proof_require: 1 <= min_needed && min_needed <= 268435456,
  proof_ensure: res => heap_next_cap_ok(cur_cap, min_needed, res),
} {
  let doubled = if cur_cap < 8 {
    8
  } else if cur_cap > HEAP_MAX_CAP / 2 {
    HEAP_MAX_CAP
  } else {
    cur_cap * 2
  }
  if doubled >= min_needed {
    doubled
  } else {
    min_needed
  }
}

///|
/// Overflow-safe target entry count for `reserve(additional)` clamped at
/// `max_cap`.
fn heap_reserve_target(
  len : Int32,
  additional : Int32,
  max_cap : Int32,
) -> Int32 where {
  proof_require: 0 <= len && len <= max_cap,
  proof_require: max_cap <= 268435456,
  proof_ensure: res => heap_reserve_target_ok(len, additional, max_cap, res),
} {
  if additional <= 0 {
    len
  } else if additional >= max_cap - len {
    max_cap
  } else {
    len + additional
  }
}

///|
/// Returns the highest internal node index `(len - 2) / 4` that owns at least
/// one child in a 4-ary heap of size `len >= 2` (Floyd's `O(n)` heapify start).
#inline
fn heap_last_parent(
  len : Int32,
) -> Int32 where {
  proof_require: len >= 2,
  proof_require: len <= 268435456,
  proof_ensure: p => heap_last_parent_ok(len, p),
} {
  (len - 2) / 4
}

///|
/// Maximum indexed-heap entry count (`2^27`), keeping `<= 50%` load sparse
/// bucket count (`<= 2^28`) free of signed 32-bit overflow.
const INDEXED_MAX_CAP : Int32 = 134217728

///|
/// Maximum sparse bucket count for `IndexedHeap` (`2 * INDEXED_MAX_CAP`).
const INDEXED_MAX_BUCKETS : Int32 = 268435456

///|
/// Computes the smallest power-of-two sparse bucket count (`0`, or `>= 16`
/// and `>= 2 * min_entries`, clamped at `INDEXED_MAX_BUCKETS`) guaranteeing
/// `<= 50%` load factor for `IndexedHeap`'s tombstone-free position table.
fn heap_index_cap(
  min_entries : Int32,
) -> Int32 where {
  proof_ensure: res => heap_index_cap_ok(min_entries, res),
} {
  if min_entries <= 0 {
    0
  } else if min_entries > INDEXED_MAX_CAP {
    INDEXED_MAX_BUCKETS
  } else {
    let target = min_entries * 2
    for cap = 16; cap < INDEXED_MAX_BUCKETS; {
      if cap >= target {
        break cap
      }
      continue cap * 2
    } nobreak {
      INDEXED_MAX_BUCKETS
    } where {
      proof_invariant: heap_is_pow2(cap),
      proof_yield: res => heap_index_cap_ok(min_entries, res),
    }
  }
}

///|
/// Computes wrap-around linear-probing distance from `home` to `slot` in a
/// table of size `cap` without division (used by backward-shift deletion).
#inline
fn heap_probe_dist(
  slot : Int32,
  home : Int32,
  cap : Int32,
) -> Int32 where {
  proof_require: cap > 0,
  proof_require: 0 <= slot && slot < cap,
  proof_require: 0 <= home && home < cap,
  proof_ensure: dist => heap_probe_dist_ok(slot, home, cap, dist),
} {
  if slot >= home {
    slot - home
  } else {
    slot - home + cap
  }
}

///|
/// Clamps a requested heap or `TopK` capacity into `[0, HEAP_MAX_CAP]`.
#inline
fn topk_clamp_k(
  k : Int32,
) -> Int32 where {
  proof_ensure: res => topk_clamp_k_ok(k, res),
} {
  if k <= 0 {
    0
  } else if k > HEAP_MAX_CAP {
    HEAP_MAX_CAP
  } else {
    k
  }
}

///|
/// Computes the bounded length of a `TopK` selector after offering one item,
/// proving `0 <= next_len <= cap` for every streaming admission step.
#inline
fn topk_next_len(
  len : Int32,
  cap : Int32,
) -> Int32 where {
  proof_require: 0 <= cap && cap <= 268435456,
  proof_require: 0 <= len && len <= cap,
  proof_ensure: next_len => topk_next_len_ok(len, cap, next_len),
} {
  if len < cap {
    len + 1
  } else {
    cap
  }
}
