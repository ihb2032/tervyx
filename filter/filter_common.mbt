// Formally verified block sizing, exact shift, and word-addressing arithmetic
// for `ihb2032/tervyx/filter`.

///|
/// Maximum supported number of 256-bit blocks (`2^25` blocks = `2^28` 32-bit
/// words = 1 GiB), keeping `num_blocks * 8` and `num_blocks * 32` free of
/// signed 32-bit overflow.
const SBBF_MAX_BLOCKS : Int32 = 33554432

///|
/// Maximum safe byte length for a serialized `SplitBlockBloom` (`2^30` bytes).
const SBBF_MAX_BYTES : Int32 = 1073741824

///|
/// Rounds `min_blocks` up to the smallest power of two in `[1, SBBF_MAX_BLOCKS]`.
fn sbbf_num_blocks(
  min_blocks : Int32,
) -> Int32 where {
  proof_ensure: res => sbbf_num_blocks_ok(min_blocks, res),
} {
  if min_blocks <= 1 {
    1
  } else if min_blocks > SBBF_MAX_BLOCKS {
    SBBF_MAX_BLOCKS
  } else {
    for cur = 1; cur < SBBF_MAX_BLOCKS; {
      if cur >= min_blocks {
        break cur
      }
      continue cur * 2
    } nobreak {
      SBBF_MAX_BLOCKS
    } where {
      proof_invariant: sbbf_is_pow2(cur),
      proof_yield: res => sbbf_num_blocks_ok(min_blocks, res),
    }
  }
}

///|
/// Computes the exact right-shift amount `32 - log2(num_blocks)` (`0` when
/// `num_blocks == 1`) so `(h_hi >> shift) & (num_blocks - 1)` matches Apache
/// Parquet's `((h >> 32) * num_blocks) >> 32` without 64-bit multiplication.
fn sbbf_block_shift(
  num_blocks : Int32,
) -> Int32 where {
  proof_require: sbbf_is_pow2(num_blocks),
  proof_ensure: shift => sbbf_block_shift_ok(num_blocks, shift),
} {
  if num_blocks == 1 {
    0
  } else {
    for cur = 2, k = 1; cur < num_blocks; {
      continue cur * 2, k + 1
    } nobreak {
      32 - k
    } where {
      proof_invariant: sbbf_pow2_exp(cur, k) && cur <= num_blocks,
      proof_yield: shift => sbbf_block_shift_ok(num_blocks, shift),
    }
  }
}

///|
/// Computes the 32-bit word index `block_idx * 8 + lane` inside `blocks`,
/// proving it stays strictly within `[0, num_blocks * 8)`.
#inline
fn sbbf_word_index(
  block_idx : Int32,
  lane : Int32,
  num_blocks : Int32,
) -> Int32 where {
  proof_require: 1 <= num_blocks && num_blocks <= 33554432,
  proof_require: 0 <= block_idx && block_idx < num_blocks,
  proof_require: 0 <= lane && lane < 8,
  proof_ensure: idx => sbbf_word_index_ok(block_idx, lane, num_blocks, idx),
} {
  block_idx * 8 + lane
}

///|
/// Computes the serialized byte length `num_blocks * 32`, proving it stays
/// strictly within `[32, SBBF_MAX_BYTES]` without signed 32-bit overflow.
#inline
fn sbbf_block_bytes(
  num_blocks : Int32,
) -> Int32 where {
  proof_require: 1 <= num_blocks && num_blocks <= 33554432,
  proof_ensure: bytes => sbbf_block_bytes_ok(num_blocks, bytes),
} {
  num_blocks * 32
}

///|
/// Maximum segment length (`2^18 = 262,144`) used by 3-wise Binary Fuse filters.
const BFUSE_MAX_SEG_LEN : Int32 = 262144

///|
/// Maximum `seg_count * seg_len` (`2^28 = 268,435,456`), keeping
/// `(seg_count + 2) * seg_len <= 268,959,744` and `2 * array_len` free of
/// signed 32-bit overflow.
const BFUSE_MAX_SEG_COUNT_LEN : Int32 = 268435456

///|
/// Computes `seg_count * seg_len`, proving it stays within
/// `[seg_len, BFUSE_MAX_SEG_COUNT_LEN]` without signed 32-bit overflow.
#inline
fn bfuse_seg_count_len(
  seg_count : Int32,
  seg_len : Int32,
) -> Int32 where {
  proof_require: 4 <= seg_len && seg_len <= 262144,
  proof_require: 1 <= seg_count && seg_count * seg_len <= 268435456,
  proof_ensure: res => bfuse_seg_count_len_ok(seg_count, seg_len, res),
} {
  seg_count * seg_len
}

///|
/// Computes the total Binary Fuse fingerprint array length
/// `seg_count_len + 2 * seg_len`, proving `array_len >= 3 * seg_len` and
/// `seg_count_len < array_len` without overflow.
#inline
fn bfuse_array_len(
  seg_count_len : Int32,
  seg_len : Int32,
) -> Int32 where {
  proof_require: 4 <= seg_len && seg_len <= 262144,
  proof_require: seg_len <= seg_count_len && seg_count_len <= 268435456,
  proof_ensure: res => bfuse_array_len_ok(seg_count_len, seg_len, res),
} {
  seg_count_len + seg_len * 2
}

///|
/// Computes the aligned base slot `h0 + seg_len` for the second 3-wise Binary
/// Fuse segment, proving it lies strictly in `[seg_len, seg_count_len + seg_len)`.
#inline
fn bfuse_h1_base(
  h0 : Int32,
  seg_len : Int32,
  seg_count_len : Int32,
) -> Int32 where {
  proof_require: 4 <= seg_len && seg_len <= 262144,
  proof_require: seg_len <= seg_count_len && seg_count_len <= 268435456,
  proof_require: 0 <= h0 && h0 < seg_count_len,
  proof_ensure: h1 => bfuse_h1_base_ok(h0, seg_len, seg_count_len, h1),
} {
  h0 + seg_len
}

///|
/// Computes the aligned base slot `h0 + 2 * seg_len` for the third 3-wise
/// Binary Fuse segment, proving it lies strictly in
/// `[2 * seg_len, seg_count_len + 2 * seg_len)`.
#inline
fn bfuse_h2_base(
  h0 : Int32,
  seg_len : Int32,
  seg_count_len : Int32,
) -> Int32 where {
  proof_require: 4 <= seg_len && seg_len <= 262144,
  proof_require: seg_len <= seg_count_len && seg_count_len <= 268435456,
  proof_require: 0 <= h0 && h0 < seg_count_len,
  proof_ensure: h2 => bfuse_h2_base_ok(h0, seg_len, seg_count_len, h2),
} {
  h0 + seg_len * 2
}
