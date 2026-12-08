// Formally verified sizing, Count-Min aggregation, and aging arithmetic shared
// across all backends, plus deterministic 32-bit block & lane hashing.

///|
/// Maximum supported table width (`2^26` 64-bit words = `2^24` 4-word cache
/// blocks), chosen so `sample_size = words * 10 <= 671,088,640 < INT32_MAX`
/// and `words * 2` (on `js`) never overflows signed 32-bit arithmetic.
const SKETCH_MAX_WORDS : Int32 = 67108864

///|
const LANE_SEED : UInt32 = 0x9E3779B1U

///|
fn clamp_sketch_cap(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: res => sketch_cap_clamped(capacity, res),
} {
  if capacity <= 8 {
    8
  } else if capacity > SKETCH_MAX_WORDS {
    SKETCH_MAX_WORDS
  } else {
    capacity
  }
}

///|
fn grow_sketch_pow2(
  cur : Int32,
  target : Int32,
) -> Int32 where {
  proof_require: cur >= 8,
  proof_require: cur <= SKETCH_MAX_WORDS,
  proof_require: target >= 8,
  proof_require: target <= SKETCH_MAX_WORDS,
  proof_decrease: sketch_grow_measure(cur, target),
  proof_ensure: res => res >= target && res >= 8 && res <= SKETCH_MAX_WORDS,
} {
  if cur >= target {
    cur
  } else if cur > SKETCH_MAX_WORDS / 2 {
    SKETCH_MAX_WORDS
  } else {
    grow_sketch_pow2(cur * 2, target)
  }
}

///|
/// Returns the power-of-two 64-bit word count (`>= 8`, `<= 2^26`) for a
/// `TinyLfuSketch` sized for `capacity`. Since every power of two `>= 8` is a
/// multiple of `4`, `words` partitions evenly into 4-word (32-byte) blocks.
fn sketch_table_words(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: words => sketch_words_ok(capacity, words),
} {
  let clamped = clamp_sketch_cap(capacity)
  if clamped <= 8 {
    8
  } else {
    grow_sketch_pow2(8, clamped)
  }
}

///|
/// Computes the Caffeine aging threshold `10 * words` without signed 32-bit
/// overflow.
fn sketch_sample_size(
  words : Int32,
) -> Int32 where {
  proof_require: words >= 8,
  proof_require: words <= SKETCH_MAX_WORDS,
  proof_ensure: sample => sketch_sample_ok(words, sample),
} {
  words * 10
}

///|
/// Returns the exact minimum of four 4-bit row counters in a Count-Min query.
#inline
fn sketch_min4(
  a : Int32,
  b : Int32,
  c : Int32,
  d : Int32,
) -> Int32 where {
  proof_ensure: res => min4_ok(a, b, c, d, res),
} {
  let ab = if a <= b { a } else { b }
  let cd = if c <= d { c } else { d }
  if ab <= cd {
    ab
  } else {
    cd
  }
}

///|
/// Computes the post-aging sample count `(cur_size - (odd_count / 4)) / 2`,
/// clamped to `0` if heavy collisions leave `odd_count / 4 > cur_size`.
fn sketch_halved_size(
  cur_size : Int32,
  odd_count : Int32,
) -> Int32 where {
  proof_require: cur_size >= 0,
  proof_require: odd_count >= 0,
  proof_ensure: res => halved_size_ok(cur_size, res),
} {
  let rem = cur_size - odd_count / 4
  if rem <= 0 {
    0
  } else {
    rem / 2
  }
}

///|
/// Fast single-multiply 32-bit avalanche mixer (zero `BigInt` on `js`).
#inline
fn spread32(h : UInt32) -> UInt32 {
  let x = (h ^ (h >> 16)) * 0x45D9F3BU
  x ^ (x >> 16)
}
