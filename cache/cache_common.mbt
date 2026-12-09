// Formally verified sizing, Count-Min aggregation, and aging arithmetic shared
// across all backends, plus deterministic 32-bit block & lane hashing and
// shared `UninitializedArray` slot helpers.

///|
const EMPTY_SLOT : Int32 = -1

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
/// Maximum supported table width (`2^26` 64-bit words = `2^24` 4-word cache
/// blocks), chosen so `sample_size = words * 10 <= 671,088,640 < INT32_MAX`
/// and `words * 2` (on `js`) never overflows signed 32-bit arithmetic.
const SKETCH_MAX_WORDS : Int32 = 67108864

///|
const LANE_SEED : UInt32 = 0x9E3779B1U

///|
#inline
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
    for cur = 8; cur < SKETCH_MAX_WORDS; {
      if cur >= clamped {
        break cur
      }
      continue cur * 2
    } nobreak {
      SKETCH_MAX_WORDS
    } where {
      proof_invariant: sketch_is_pow2(cur),
      proof_yield: res => sketch_words_ok(capacity, res),
    }
  }
}

///|
/// Computes the Caffeine aging threshold `10 * words` without signed 32-bit
/// overflow.
#inline
fn sketch_sample_size(
  words : Int32,
) -> Int32 where {
  proof_require: words >= 8,
  proof_require: words <= 67108864,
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
/// Maximum supported cache entry capacity (`2^27`), chosen so a `<= 50%` load
/// open-addressing index table (`index_cap <= 2^28`) never overflows `Int32`.
const CACHE_MAX_CAP : Int32 = 134217728

///|
/// Maximum fixed open-addressing bucket count (`2 * CACHE_MAX_CAP`).
const CACHE_MAX_BUCKETS : Int32 = 268435456

///|
/// Maximum 4-way FIFO Ghost set count (`CACHE_MAX_CAP / 4`).
const GHOST_MAX_SETS : Int32 = 33554432

///|
#inline
fn clamp_cache_cap(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: res => cache_cap_clamped(capacity, res),
} {
  if capacity <= 0 {
    0
  } else if capacity > CACHE_MAX_CAP {
    CACHE_MAX_CAP
  } else {
    capacity
  }
}

///|
/// Computes the fixed power-of-two open-addressing bucket count (`>= 16`,
/// `>= 2 * max_cap`, `<= 2^28`) guaranteeing `<= 50%` load factor and at least
/// half the table empty at all times.
fn cache_index_cap(
  max_cap : Int32,
) -> Int32 where {
  proof_ensure: res => cache_index_cap_ok(max_cap, res),
} {
  if max_cap <= 0 {
    0
  } else if max_cap > CACHE_MAX_CAP {
    CACHE_MAX_BUCKETS
  } else {
    let target = max_cap * 2
    for cur = 16; cur < CACHE_MAX_BUCKETS; {
      if cur >= target {
        break cur
      }
      continue cur * 2
    } nobreak {
      CACHE_MAX_BUCKETS
    } where {
      proof_invariant: cache_index_is_pow2(cur),
      proof_yield: res => cache_index_cap_ok(max_cap, res),
    }
  }
}

///|
/// Computes the wrap-around linear-probing distance from `home` to `slot`
/// inside a table of size `cap` without division (used by backward-shift
/// deletion to keep probe chains tombstone-free).
#inline
fn cache_probe_dist(
  slot : Int32,
  home : Int32,
  cap : Int32,
) -> Int32 where {
  proof_require: cap > 0,
  proof_require: 0 <= slot && slot < cap,
  proof_require: 0 <= home && home < cap,
  proof_ensure: dist => probe_dist_ok(slot, home, cap, dist),
} {
  if slot >= home {
    slot - home
  } else {
    slot - home + cap
  }
}

///|
/// Computes the S3-FIFO Small queue capacity (~10% of `max_cap`, at least `1`
/// when `max_cap >= 2`, leaving `main_cap = max_cap - small_cap >= 1`).
fn s3fifo_small_cap(
  max_cap : Int32,
) -> Int32 where {
  proof_require: max_cap >= 0,
  proof_require: max_cap <= 134217728,
  proof_ensure: small_cap => s3fifo_small_cap_ok(max_cap, small_cap),
} {
  if max_cap <= 1 {
    0
  } else {
    let tenth = max_cap / 10
    if tenth < 1 {
      1
    } else {
      tenth
    }
  }
}

///|
/// Saturating 2-bit frequency increment (`0..=3`) for S3-FIFO entries.
#inline
fn s3fifo_inc_freq(
  freq : Int32,
) -> Int32 where {
  proof_require: 0 <= freq && freq <= 3,
  proof_ensure: res => freq2_inc_ok(freq, res),
} {
  if freq < 3 {
    freq + 1
  } else {
    3
  }
}

///|
/// Saturating 2-bit frequency decrement (`0..=3`) for S3-FIFO Main queue
/// second-chance reinsertion.
#inline
fn s3fifo_dec_freq(
  freq : Int32,
) -> Int32 where {
  proof_require: 0 <= freq && freq <= 3,
  proof_ensure: res => freq2_dec_ok(freq, res),
} {
  if freq > 0 {
    freq - 1
  } else {
    0
  }
}

///|
/// Computes the power-of-two number of 4-way FIFO Ghost sets (`sets * 4 >=
/// main_cap`, `sets <= 2^25`) for `S3FifoCache`.
fn s3fifo_ghost_sets(
  main_cap : Int32,
) -> Int32 where {
  proof_require: main_cap >= 0,
  proof_require: main_cap <= 134217728,
  proof_ensure: sets => s3fifo_ghost_sets_ok(main_cap, sets),
} {
  if main_cap <= 0 {
    0
  } else {
    let q = main_cap / 4
    let target = if q * 4 < main_cap { q + 1 } else { q }
    for cur = 1; cur < GHOST_MAX_SETS; {
      if cur >= target {
        break cur
      }
      continue cur * 2
    } nobreak {
      GHOST_MAX_SETS
    } where {
      proof_invariant: ghost_sets_is_pow2(cur),
      proof_yield: res => s3fifo_ghost_sets_ok(main_cap, res),
    }
  }
}

///|
/// Fast single-multiply 32-bit avalanche mixer (zero `BigInt` on `js`).
#inline
fn spread32(h : UInt32) -> UInt32 {
  let x = (h ^ (h >> 16)) * 0x45D9F3BU
  x ^ (x >> 16)
}
