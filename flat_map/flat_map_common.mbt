// Formally verified SwissTable sizing helpers, control-byte constants, and
// H1/H2 bit-extraction helpers shared across `FlatHashMap`, `FlatHashSet`,
// `IntMap`, `IntSet`, and `SortedFlatMap`.

///|
const GROUP_WIDTH : Int32 = 16

///|
const CTRL_EMPTY : Byte = b'\x80'

///|
const CTRL_DELETED : Byte = b'\xFE'

///|
const SWISS_MAX_CAP : Int32 = 536870912

///|
const SWISS_MAX_ENTRIES : Int32 = 469762048

///|
/// Computes the 7/8 SwissTable max load for `cap >= 16`.
///
/// Formally proved to satisfy `0 < result < cap`, guaranteeing at least one
/// `CTRL_EMPTY` slot in every table so open-addressing probe loops terminate.
#inline
fn max_load_for(
  cap : Int32,
) -> Int32 where {
  proof_require: cap >= 16,
  proof_ensure: res => swiss_max_load_ok(cap, res),
} {
  cap - cap / 8
}

///|
/// Computes the smallest power-of-two capacity `>= 16` (clamped at
/// `SWISS_MAX_CAP`) whose 7/8 load accommodates `min_entries`, or `0` when
/// `min_entries <= 0`.
fn next_pow2_cap(
  min_entries : Int32,
) -> Int32 where {
  proof_ensure: res => next_pow2_cap_ok(min_entries, res),
} {
  if min_entries <= 0 {
    0
  } else if min_entries > SWISS_MAX_ENTRIES {
    SWISS_MAX_CAP
  } else {
    for cap = 16; cap < SWISS_MAX_CAP; {
      if max_load_for(cap) >= min_entries {
        break cap
      }
      continue cap * 2
    } nobreak {
      SWISS_MAX_CAP
    } where {
      proof_invariant: swiss_is_pow2(cap),
      proof_yield: res => next_pow2_cap_ok(min_entries, res),
    }
  }
}

///|
/// Overflow-safe target entry count for `reserve(additional)`.
fn swiss_reserve_target(
  len : Int32,
  additional : Int32,
) -> Int32 where {
  proof_require: 0 <= len && len <= 469762048,
  proof_ensure: res => swiss_reserve_target_ok(len, additional, res),
} {
  if additional <= 0 {
    len
  } else if additional >= SWISS_MAX_ENTRIES - len {
    SWISS_MAX_ENTRIES
  } else {
    len + additional
  }
}

///|
/// Overflow-safe next capacity when `growth_left == 0`: rehashes in place when
/// tombstones dominate or `cap` is already at `SWISS_MAX_CAP`; otherwise
/// doubles capacity.
fn swiss_next_growth_cap(
  cap : Int32,
  len : Int32,
) -> Int32 where {
  proof_require: swiss_is_pow2(cap),
  proof_require: 0 <= len && len <= cap - cap / 8,
  proof_ensure: res => swiss_growth_cap_ok(cap, len, res),
} {
  if len < max_load_for(cap) / 2 || cap >= SWISS_MAX_CAP {
    cap
  } else {
    cap * 2
  }
}

///|
#inline
fn max_cap(
  entries_len : Int32,
  capacity : Int32,
) -> Int32 where {
  proof_require: entries_len >= 0,
  proof_ensure: res => res >= 0 && res >= entries_len && res >= capacity,
} {
  if entries_len > capacity {
    entries_len
  } else {
    capacity
  }
}

///|
#inline
fn h2_tag(h : UInt32) -> Byte {
  (h >> 25).to_byte()
}

///|
#inline
fn h1_index(h : UInt32, mask : Int32) -> Int32 {
  h.reinterpret_as_int() & mask
}
