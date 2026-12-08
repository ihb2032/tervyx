// Formally verified SwissTable sizing, dense pool growth, and swap-remove
// index bounds shared across SIMD (`wasm`, `native`) and scalar (`wasm-gc`,
// `js`) probing backends.

///|
const GROUP_WIDTH : Int32 = 16

///|
const CTRL_EMPTY : Byte = b'\x80'

///|
const CTRL_DELETED : Byte = b'\xFE'

///|
/// Maximum sparse bucket capacity (`2^29`), keeping `7/8` load below `2^29`
/// and `cap + GROUP_WIDTH` free of signed 32-bit overflow.
const MAX_BUCKET_CAP : Int32 = 536870912

///|
/// Maximum dense entry capacity (`2^27`).
const MAX_DENSE_CAP : Int32 = 134217728

///|
/// Computes the `7/8` load threshold `cap - cap / 8`, guaranteeing at least one
/// `CTRL_EMPTY` slot in every valid table so probe loops always terminate.
fn index_max_load(
  cap : Int32,
) -> Int32 where {
  proof_require: cap >= 16,
  proof_require: cap <= MAX_BUCKET_CAP,
  proof_ensure: res => index_max_load_ok(cap, res),
} {
  cap - cap / 8
}

///|
fn index_grow_pow2(
  cap : Int32,
  min_entries : Int32,
) -> Int32 where {
  proof_require: cap >= 16,
  proof_require: cap <= MAX_BUCKET_CAP,
  proof_require: min_entries >= 1,
  proof_require: min_entries <= MAX_DENSE_CAP,
  proof_decrease: index_grow_measure(cap, min_entries),
  proof_ensure: res => {
    res >= 16 && res - res / 8 >= min_entries && res <= MAX_BUCKET_CAP
  },
} {
  if cap - cap / 8 >= min_entries {
    cap
  } else {
    index_grow_pow2(cap * 2, min_entries)
  }
}

///|
/// Computes the smallest power-of-two sparse bucket count (`0`, or `>= 16`)
/// whose `7/8` load covers `min_entries`.
fn index_next_pow2_cap(
  min_entries : Int32,
) -> Int32 where {
  proof_require: min_entries <= MAX_DENSE_CAP,
  proof_ensure: cap => index_next_pow2_ok(min_entries, cap),
} {
  if min_entries <= 0 {
    0
  } else {
    index_grow_pow2(16, min_entries)
  }
}

///|
/// Computes the next dense entry array capacity (`>= max(8, cur_cap, min_needed)`,
/// doubling when safe without signed 32-bit overflow).
fn index_dense_next_cap(
  cur_cap : Int32,
  min_needed : Int32,
) -> Int32 where {
  proof_require: cur_cap >= 0,
  proof_require: cur_cap <= MAX_DENSE_CAP,
  proof_require: min_needed >= 1,
  proof_require: min_needed <= MAX_DENSE_CAP,
  proof_ensure: res => index_dense_cap_ok(cur_cap, min_needed, res),
} {
  let doubled = if cur_cap < 8 {
    8
  } else if cur_cap > MAX_DENSE_CAP / 2 {
    MAX_DENSE_CAP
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
/// Returns the dense tail index `len - 1` swapped into vacated slot `idx`
/// during `O(1)` `swap_remove`, proving `0 <= idx <= last < len`.
#inline
fn index_swap_back_idx(
  idx : Int32,
  len : Int32,
) -> Int32 where {
  proof_require: 0 <= idx && idx < len,
  proof_ensure: last => index_swap_back_ok(idx, len, last),
} {
  len - 1
}

///|
#inline
fn h1_index(h : UInt32, mask : Int32) -> Int32 {
  h.reinterpret_as_int() & mask
}

///|
#inline
fn h2_tag(h : UInt32) -> Byte {
  ((h >> 25) & 0x7FU).to_byte()
}
