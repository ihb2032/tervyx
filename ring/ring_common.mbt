// Formally verified capacity, power-of-two sizing, contiguous-segment,
// slice-range arithmetic, and `UninitializedArray` slot helpers shared across
// all backends.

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
/// Maximum supported logical capacity (`2^29`), chosen so `phys_cap <= 2^29`
/// and `head + len < 2 * phys_cap <= 2^30`, preventing signed 32-bit overflow.
const RING_MAX_CAP : Int32 = 536870912

///|
fn clamp_ring_cap(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: res => ring_cap_clamped(capacity, res),
} {
  if capacity <= 0 {
    0
  } else if capacity > RING_MAX_CAP {
    RING_MAX_CAP
  } else {
    capacity
  }
}

///|
/// Returns `0` for `cap <= 0`, or the smallest power of two `>= cap`
/// (clamped at `RING_MAX_CAP`).
fn ring_phys_cap(
  cap : Int32,
) -> Int32 where {
  proof_ensure: res => ring_phys_cap_ok(cap, res),
} {
  if cap <= 0 {
    0
  } else if cap > RING_MAX_CAP {
    RING_MAX_CAP
  } else {
    for phys = 1; phys < RING_MAX_CAP; {
      if phys >= cap {
        break phys
      }
      continue phys * 2
    } nobreak {
      RING_MAX_CAP
    } where {
      proof_invariant: ring_is_pow2(phys),
      proof_yield: res => ring_phys_cap_ok(cap, res),
    }
  }
}

///|
/// Computes the length of the first contiguous physical segment `[head, head + first)`
/// for logical range `[head, head + len)` inside a circular buffer of physical
/// capacity `phys_cap`. The remaining `second = len - first` elements wrap to
/// `[0, second)` with `second <= head` (scalar return avoids tuple allocation).
#inline
fn ring_first_len(
  head : Int32,
  len : Int32,
  phys_cap : Int32,
) -> Int32 where {
  proof_require: phys_cap >= 0,
  proof_require: len >= 0,
  proof_require: len <= phys_cap,
  proof_require: (phys_cap == 0 && head == 0) || (0 <= head && head < phys_cap),
  proof_ensure: first => ring_first_len_ok(head, len, phys_cap, first),
} {
  if len == 0 {
    0
  } else {
    let tail_space = phys_cap - head
    if len <= tail_space {
      len
    } else {
      tail_space
    }
  }
}

///|
/// Clamps a caller-supplied `(offset, requested)` slice against a buffer of
/// length `buf_len`, guaranteeing `0 <= res` and `offset + res <= buf_len`.
#inline
fn clamp_range_len(
  buf_len : Int32,
  offset : Int32,
  requested : Int32,
) -> Int32 where {
  proof_require: buf_len >= 0,
  proof_ensure: res => range_len_ok(buf_len, offset, requested, res),
} {
  if offset < 0 || offset >= buf_len || requested <= 0 {
    0
  } else {
    let avail = buf_len - offset
    if requested <= avail {
      requested
    } else {
      avail
    }
  }
}

///|
/// Computes the total number of bytes discarded when appending `src_len` bytes
/// with sliding-window overwrite into a ring of logical capacity `max_cap`
/// currently holding `cur_len` bytes.
#inline
fn ring_overwrite_drop(
  cur_len : Int32,
  max_cap : Int32,
  src_len : Int32,
) -> Int32 where {
  proof_require: max_cap >= 0,
  proof_require: cur_len >= 0,
  proof_require: cur_len <= max_cap,
  proof_require: src_len >= 0,
  proof_ensure: dropped => overwrite_drop_ok(cur_len, max_cap, src_len, dropped),
} {
  if src_len >= max_cap {
    cur_len + (src_len - max_cap)
  } else {
    let avail = max_cap - cur_len
    if src_len <= avail {
      0
    } else {
      src_len - avail
    }
  }
}
