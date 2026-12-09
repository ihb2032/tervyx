// Formally verified SwissTable sizing invariants and shared probing helpers
// across `ihb2032/tervyx/intern`.

///|
const GROUP_WIDTH : Int32 = 16

///|
const CTRL_EMPTY : Byte = b'\x80'

///|
const INTERN_MAX_BUCKETS : Int32 = 268435456

///|
#inline
fn intern_clamp_entries(n : Int32) -> Int32 {
  if n > INTERN_MAX_ENTRIES {
    INTERN_MAX_ENTRIES
  } else {
    n
  }
}

///|
/// Maximum entries permitted at `7/8` load (`cap - cap / 8`), proving at least
/// one `CTRL_EMPTY` byte remains in every non-empty SwissTable so probes always
/// terminate.
#inline
fn intern_max_load(
  cap : Int32,
) -> Int32 where {
  proof_require: 16 <= cap && cap <= 268435456,
  proof_ensure: load => intern_max_load_ok(cap, load),
} {
  cap - cap / 8
}

///|
/// Computes the smallest power-of-two bucket count (`0`, or `>= 16`) whose
/// `7/8` load threshold accommodates `min_entries` (clamped at
/// `INTERN_MAX_ENTRIES`).
fn intern_next_pow2_cap(
  min_entries : Int32,
) -> Int32 where {
  proof_ensure: cap => intern_next_pow2_ok(min_entries, cap),
} {
  if min_entries <= 0 {
    0
  } else if min_entries > INTERN_MAX_ENTRIES {
    INTERN_MAX_BUCKETS
  } else {
    for cap = 16; cap < INTERN_MAX_BUCKETS; {
      if intern_max_load(cap) >= min_entries {
        break cap
      }
      continue cap * 2
    } nobreak {
      INTERN_MAX_BUCKETS
    } where {
      proof_invariant: intern_is_pow2(cap),
      proof_yield: res => intern_next_pow2_ok(min_entries, res),
    }
  }
}

///|
/// Overflow-safe target entry count for `reserve(additional)`.
fn intern_reserve_target(
  len : Int32,
  additional : Int32,
) -> Int32 where {
  proof_require: 0 <= len && len <= 134217728,
  proof_ensure: res => intern_reserve_target_ok(len, additional, res),
} {
  if additional <= 0 {
    len
  } else if additional >= INTERN_MAX_ENTRIES - len {
    INTERN_MAX_ENTRIES
  } else {
    len + additional
  }
}

///|
/// Overflow-safe next bucket capacity on growth (`0 -> 16`, doubling up to
/// `INTERN_MAX_BUCKETS`).
fn intern_next_bucket_cap(
  cur : Int32,
) -> Int32 where {
  proof_require: cur == 0 || intern_is_pow2(cur),
  proof_ensure: res => intern_next_bucket_cap_ok(cur, res),
} {
  if cur == 0 {
    16
  } else if cur >= INTERN_MAX_BUCKETS {
    INTERN_MAX_BUCKETS
  } else {
    cur * 2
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

///|
/// Zero-allocation byte-for-byte equality between a stored `Bytes` and a
/// `BytesView`.
#inline
fn bytes_eq_view(stored : Bytes, view : BytesView) -> Bool {
  stored.length() == view.length() && stored[:] == view
}
