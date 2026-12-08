// Formally verified SwissTable sizing invariants and fast zero-BigInt 32-bit
// hashing helpers shared across `ihb2032/tervyx/intern`.

///|
const GROUP_WIDTH : Int32 = 16

///|
const CTRL_EMPTY : Byte = b'\x80'

///|
const INTERN_MAX_BUCKETS : Int32 = 268435456

///|
/// Maximum entries permitted at `7/8` load (`cap - cap / 8`), proving at least
/// one `CTRL_EMPTY` byte remains in every non-empty SwissTable so probes always
/// terminate.
#inline
fn intern_max_load(
  cap : Int32,
) -> Int32 where {
  proof_require: 16 <= cap && cap <= INTERN_MAX_BUCKETS,
  proof_ensure: load => intern_max_load_ok(cap, load),
} {
  cap - cap / 8
}

///|
fn intern_grow_pow2(
  cur : Int32,
  target : Int32,
) -> Int32 where {
  proof_require: 16 <= cur && cur <= INTERN_MAX_BUCKETS,
  proof_require: 1 <= target && target <= INTERN_MAX_BUCKETS,
  proof_decrease: intern_pow2_measure(cur, target),
  proof_ensure: res => res >= target && 16 <= res && res <= INTERN_MAX_BUCKETS,
} {
  if cur >= target {
    cur
  } else if cur >= INTERN_MAX_BUCKETS / 2 {
    INTERN_MAX_BUCKETS
  } else {
    intern_grow_pow2(cur * 2, target)
  }
}

///|
/// Computes the smallest power-of-two bucket count (`0`, or `>= 16`) whose
/// `7/8` load threshold accommodates `min_entries`.
fn intern_next_pow2_cap(
  min_entries : Int32,
) -> Int32 where {
  proof_require: min_entries <= INTERN_MAX_ENTRIES,
  proof_ensure: cap => intern_next_pow2_ok(min_entries, cap),
} {
  if min_entries <= 0 {
    0
  } else {
    // Need cap - cap / 8 >= min_entries <=> 7 * cap / 8 >= min_entries.
    // Rounding up min_entries * 8 / 7 <= min_entries + (min_entries + 6) / 7.
    let needed = min_entries + (min_entries + 6) / 7
    let target = if needed < 16 { 16 } else { needed }
    intern_grow_pow2(16, target)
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
  ((h >> 25) & 0x7FU).to_byte()
}

///|
/// Fast, zero-BigInt, full-avalanche 32-bit hash of a `StringView` directly
/// over its backing UTF-16 code units (2 code units / 32 bits per step +
/// Murmur3 `fmix32` finalizer).
///
/// Produces bit-exact identical hashes across `wasm`, `wasm-gc`, `js`, and
/// `native` with zero allocations.
fn hash_string_view32(s : StringView) -> UInt32 {
  let raw = s.data()
  let start = s.start_offset()
  let len = s.length()
  let end = start + len
  let mut h : Int32 = len ^ -1640531535 // 0x9E3779B1
  let mut i = start
  let limit = end - 1
  while i < limit {
    let w = raw.unsafe_get(i).to_int() | (raw.unsafe_get(i + 1).to_int() << 16)
    h = (h ^ w) * -2048144777 // 0x85EBCA77
    let hu = h.reinterpret_as_uint()
    h = ((hu << 13) | (hu >> 19)).reinterpret_as_int()
    i += 2
  }
  if i < end {
    h = (h ^ raw.unsafe_get(i).to_int()) * -2048144777
  }
  // Murmur3 fmix32 finalizer for full H1/H2 bit avalanche
  let u1 = h.reinterpret_as_uint()
  let h1 = ((u1 ^ (u1 >> 16)).reinterpret_as_int() * -2048144789).reinterpret_as_uint() // 0x85EBCA6B
  let h2 = ((h1 ^ (h1 >> 13)).reinterpret_as_int() * -1028477387).reinterpret_as_uint() // 0xC2B2AE35
  h2 ^ (h2 >> 16)
}

///|
/// Fast, zero-BigInt, full-avalanche 32-bit hash of a `BytesView` directly
/// over its backing byte buffer (4 bytes / 32 bits per step + Murmur3 `fmix32`
/// finalizer).
///
/// Produces bit-exact identical hashes across `wasm`, `wasm-gc`, `js`, and
/// `native` with zero allocations.
fn hash_bytes_view32(v : BytesView) -> UInt32 {
  let buf = v.data()
  let start = v.start_offset()
  let len = v.length()
  let end = start + len
  let mut h : Int32 = len ^ -1640531535 // 0x9E3779B1
  let mut i = start
  let limit = end - 3
  while i < limit {
    let w = buf.unsafe_get(i).to_int() |
      (buf.unsafe_get(i + 1).to_int() << 8) |
      (buf.unsafe_get(i + 2).to_int() << 16) |
      (buf.unsafe_get(i + 3).to_int() << 24)
    h = (h ^ w) * -2048144777 // 0x85EBCA77
    let hu = h.reinterpret_as_uint()
    h = ((hu << 13) | (hu >> 19)).reinterpret_as_int()
    i += 4
  }
  if i < end {
    let mut tail = 0
    let mut shift = 0
    while i < end {
      tail = tail | (buf.unsafe_get(i).to_int() << shift)
      shift += 8
      i += 1
    }
    h = (h ^ tail) * -2048144777
  }
  let u1 = h.reinterpret_as_uint()
  let h1 = ((u1 ^ (u1 >> 16)).reinterpret_as_int() * -2048144789).reinterpret_as_uint()
  let h2 = ((h1 ^ (h1 >> 13)).reinterpret_as_int() * -1028477387).reinterpret_as_uint()
  h2 ^ (h2 >> 16)
}

///|
/// Zero-allocation byte-for-byte equality between a stored `Bytes` and a
/// `BytesView`.
#inline
fn bytes_eq_view(stored : Bytes, view : BytesView) -> Bool {
  stored.length() == view.length() && stored[:] == view
}
