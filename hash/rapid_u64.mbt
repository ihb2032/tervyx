// Native 64-bit XXH64 backend (`wasm`, `wasm-gc`, `native`).
//
// SAFETY NOTE
// Every `unsafe_read_uint64_le`, `unsafe_read_uint32_le`, and `unsafe_get`
// index is bounded by `[start, end)` where `end = start + len` derives from
// the owning `BytesView` / `StringView`, and each loop guard checks the exact
// stride (`32`, `8`, `4`, or `1`) before reading.

///|
fn hash_bytes_impl(data : BytesView, seed : UInt64) -> UInt64 {
  let buf = data.data()
  let start = data.start_offset()
  let len = data.length()
  let end = start + len
  let mut i = start
  let mut h = if len >= 32 {
    let mut v1 = seed + PRIME64_1 + PRIME64_2
    let mut v2 = seed + PRIME64_2
    let mut v3 = seed
    let mut v4 = seed - PRIME64_1
    let limit = end - 32
    while i <= limit {
      v1 = xxh64_round(v1, buf.unsafe_read_uint64_le(i))
      v2 = xxh64_round(v2, buf.unsafe_read_uint64_le(i + 8))
      v3 = xxh64_round(v3, buf.unsafe_read_uint64_le(i + 16))
      v4 = xxh64_round(v4, buf.unsafe_read_uint64_le(i + 24))
      i += 32
    }
    let acc = rotl64(v1, 1) + rotl64(v2, 7) + rotl64(v3, 12) + rotl64(v4, 18)
    let acc = xxh64_merge_round(acc, v1)
    let acc = xxh64_merge_round(acc, v2)
    let acc = xxh64_merge_round(acc, v3)
    xxh64_merge_round(acc, v4)
  } else {
    seed + PRIME64_5
  }
  h = h + len.to_uint64()
  while i + 8 <= end {
    h = rotl64(h ^ xxh64_round(0UL, buf.unsafe_read_uint64_le(i)), 27) *
      PRIME64_1 +
      PRIME64_4
    i += 8
  }
  if i + 4 <= end {
    h = rotl64(h ^ (buf.unsafe_read_uint32_le(i).to_uint64() * PRIME64_1), 23) *
      PRIME64_2 +
      PRIME64_3
    i += 4
  }
  while i < end {
    h = rotl64(h ^ (buf.unsafe_get(i).to_uint64() * PRIME64_5), 11) * PRIME64_1
    i += 1
  }
  xxh64_avalanche(h)
}

///|
#inline
fn read_str_u64(raw : String, off : Int32) -> UInt64 {
  raw.unsafe_get(off).to_uint64() |
  (raw.unsafe_get(off + 1).to_uint64() << 16) |
  (raw.unsafe_get(off + 2).to_uint64() << 32) |
  (raw.unsafe_get(off + 3).to_uint64() << 48)
}

///|
fn hash_string_impl(s : StringView, seed : UInt64) -> UInt64 {
  let raw = s.data()
  let start = s.start_offset()
  let len = s.length()
  let end = start + len
  let mut h = seed + PRIME64_5 + len.to_uint64()
  let mut i = start
  while i + 8 <= end {
    h = xxh64_round(h, read_str_u64(raw, i))
    h = xxh64_round(h, read_str_u64(raw, i + 4))
    i += 8
  }
  if i + 4 <= end {
    h = xxh64_round(h, read_str_u64(raw, i))
    i += 4
  }
  while i < end {
    h = rotl64(h ^ (raw.unsafe_get(i).to_uint64() * PRIME64_5), 11) * PRIME64_1
    i += 1
  }
  xxh64_avalanche(h)
}
