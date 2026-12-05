///|
/// Finds the first index of `needle` in `haystack`.
/// Uses 16-byte `V128` SIMD scanning on `wasm`/`wasm-gc`/`native` and a tight
/// scalar loop on `js`.
pub fn find_byte(haystack : BytesView, needle : Byte) -> Int32? {
  find_byte_impl(haystack, needle)
}

///|
/// Finds the last index of `needle` in `haystack`.
pub fn rfind_byte(haystack : BytesView, needle : Byte) -> Int32? {
  rfind_byte_impl(haystack, needle)
}

///|
/// Finds the first index of either `b1` or `b2` in `haystack`.
pub fn find_byte2(haystack : BytesView, b1 : Byte, b2 : Byte) -> Int32? {
  find_byte2_impl(haystack, b1, b2)
}

///|
/// Finds the first index of `b1`, `b2`, or `b3` in `haystack`.
pub fn find_byte3(
  haystack : BytesView,
  b1 : Byte,
  b2 : Byte,
  b3 : Byte,
) -> Int32? {
  find_byte3_impl(haystack, b1, b2, b3)
}

///|
/// Counts occurrences of `needle` in `haystack`.
pub fn count_byte(haystack : BytesView, needle : Byte) -> Int32 {
  count_byte_impl(haystack, needle)
}

///|
/// Finds the first non-ASCII byte (`>= 0x80`) in `data`, or `None` if all bytes
/// are valid 7-bit ASCII.
pub fn find_non_ascii(data : BytesView) -> Int32? {
  find_non_ascii_impl(data)
}

///|
/// Returns `true` if every byte in `data` is valid 7-bit ASCII (`<= 0x7F`).
pub fn is_valid_ascii(data : BytesView) -> Bool {
  find_non_ascii(data) is None
}

///|
/// Returns `true` if `b` belongs to this `SearchValues` set.
pub fn SearchValues::contains(self : SearchValues, b : Byte) -> Bool {
  self.table.unsafe_get(b.to_int()) != b'\x00'
}

///|
fn bytes_match_inner(
  haystack : BytesView,
  pos : Int32,
  needle : BytesView,
  nlen : Int32,
) -> Bool {
  for j in 1..<(nlen - 1) {
    if haystack.unsafe_get(pos + j) != needle.unsafe_get(j) {
      return false
    }
  }
  true
}

///|
/// Finds the first index of `needle` inside `haystack`. Returns `Some(0)` for
/// an empty `needle`.
pub fn find_bytes(haystack : BytesView, needle : BytesView) -> Int32? {
  let hlen = haystack.length()
  let nlen = needle.length()
  if nlen == 0 {
    return Some(0)
  }
  if nlen > hlen {
    return None
  }
  if nlen == 1 {
    return find_byte(haystack, needle.unsafe_get(0))
  }
  find_bytes_multi(haystack, needle, hlen, nlen)
}
