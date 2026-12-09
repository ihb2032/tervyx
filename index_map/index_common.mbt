// Formally verified SwissTable sizing, overflow-safe reserve targets, dense
// pool growth, and `UninitializedArray` slot helpers shared across SIMD
// (`wasm`, `native`) and scalar (`wasm-gc`, `js`) probing backends.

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
/// Sparse bucket capacity whose `7/8` load (`234_881_024`) covers
/// `MAX_DENSE_CAP` (`134_217_728`).
const MAX_DENSE_BUCKETS : Int32 = 268435456

///|
/// Computes the `7/8` load threshold `cap - cap / 8`, guaranteeing at least one
/// `CTRL_EMPTY` slot in every valid table so probe loops always terminate.
#inline
fn index_max_load(
  cap : Int32,
) -> Int32 where {
  proof_require: cap >= 16,
  proof_require: cap <= 536870912,
  proof_ensure: res => index_max_load_ok(cap, res),
} {
  cap - cap / 8
}

///|
/// Computes the smallest power-of-two sparse bucket count (`0`, or `>= 16`)
/// whose `7/8` load covers `min_entries` (clamped at `MAX_DENSE_CAP`).
fn index_next_pow2_cap(
  min_entries : Int32,
) -> Int32 where {
  proof_ensure: cap => index_next_pow2_ok(min_entries, cap),
} {
  if min_entries <= 0 {
    0
  } else if min_entries > MAX_DENSE_CAP {
    MAX_DENSE_BUCKETS
  } else {
    for cap = 16; cap < MAX_DENSE_BUCKETS; {
      if index_max_load(cap) >= min_entries {
        break cap
      }
      continue cap * 2
    } nobreak {
      MAX_DENSE_BUCKETS
    } where {
      proof_invariant: index_is_pow2(cap),
      proof_yield: res => index_next_pow2_ok(min_entries, res),
    }
  }
}

///|
/// Overflow-safe target entry count for `reserve(additional)`.
fn index_reserve_target(
  len : Int32,
  additional : Int32,
) -> Int32 where {
  proof_require: 0 <= len && len <= 134217728,
  proof_ensure: res => index_reserve_target_ok(len, additional, res),
} {
  if additional <= 0 {
    len
  } else if additional >= MAX_DENSE_CAP - len {
    MAX_DENSE_CAP
  } else {
    len + additional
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
  proof_require: cur_cap <= 134217728,
  proof_require: min_needed >= 1,
  proof_require: min_needed <= 134217728,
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
/// Overflow-safe next sparse bucket capacity when `growth_left == 0`: rebuilds
/// in place when tombstones dominate or `bucket_cap` is already at
/// `MAX_BUCKET_CAP`; otherwise doubles capacity.
fn index_next_bucket_cap(
  bucket_cap : Int32,
  len : Int32,
) -> Int32 where {
  proof_require: index_is_pow2(bucket_cap),
  proof_require: 0 <= len && len <= bucket_cap - bucket_cap / 8,
  proof_ensure: res => index_next_bucket_cap_ok(bucket_cap, len, res),
} {
  if len < index_max_load(bucket_cap) / 2 || bucket_cap >= MAX_BUCKET_CAP {
    bucket_cap
  } else {
    bucket_cap * 2
  }
}

///|
#inline
fn h1_index(h : UInt32, mask : Int32) -> Int32 {
  h.reinterpret_as_int() & mask
}

///|
#inline
fn h2_tag(h : UInt32) -> Byte {
  (h >> 25).to_byte()
}
