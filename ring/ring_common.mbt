// Formally verified capacity, power-of-two sizing, and contiguous-segment
// arithmetic shared across all backends.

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
fn grow_ring_pow2(
  cur : Int32,
  cap : Int32,
) -> Int32 where {
  proof_require: cur >= 1,
  proof_require: cur <= 1073741824,
  proof_require: cap >= 1,
  proof_require: cap <= RING_MAX_CAP,
  proof_decrease: ring_grow_measure(cur, cap),
  proof_ensure: res => ring_phys_cap_ok(cap, res),
} {
  if cur >= cap {
    cur
  } else {
    grow_ring_pow2(cur * 2, cap)
  }
}

///|
/// Returns `0` for `cap <= 0`, or the smallest power of two `>= cap`
/// (up to `RING_MAX_CAP`).
fn ring_phys_cap(
  cap : Int32,
) -> Int32 where {
  proof_require: cap <= RING_MAX_CAP,
  proof_ensure: res => ring_phys_cap_ok(cap, res),
} {
  if cap <= 0 {
    0
  } else {
    grow_ring_pow2(1, cap)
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
