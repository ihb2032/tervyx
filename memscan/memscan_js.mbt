///|
fn find_byte_impl(haystack : BytesView, needle : Byte) -> Int32? {
  for i in 0..<haystack.length() {
    if haystack.unsafe_get(i) == needle {
      return Some(i)
    }
  }
  None
}

///|
fn rfind_byte_impl(haystack : BytesView, needle : Byte) -> Int32? {
  for i in haystack.length()>..0 {
    if haystack.unsafe_get(i) == needle {
      return Some(i)
    }
  }
  None
}

///|
fn find_byte2_impl(haystack : BytesView, b1 : Byte, b2 : Byte) -> Int32? {
  for i in 0..<haystack.length() {
    let c = haystack.unsafe_get(i)
    if c == b1 || c == b2 {
      return Some(i)
    }
  }
  None
}

///|
fn find_byte3_impl(
  haystack : BytesView,
  b1 : Byte,
  b2 : Byte,
  b3 : Byte,
) -> Int32? {
  for i in 0..<haystack.length() {
    let c = haystack.unsafe_get(i)
    if c == b1 || c == b2 || c == b3 {
      return Some(i)
    }
  }
  None
}

///|
fn count_byte_impl(haystack : BytesView, needle : Byte) -> Int32 {
  for i in 0..<haystack.length(); count = 0 {
    continue if haystack.unsafe_get(i) == needle { count + 1 } else { count }
  } nobreak {
    count
  }
}

///|
fn find_all_byte_into_impl(
  haystack : BytesView,
  needle : Byte,
  dst : Array[Int32],
) -> Unit {
  for i in 0..<haystack.length() {
    if haystack.unsafe_get(i) == needle {
      dst.push(i)
    }
  }
}

///|
fn find_non_ascii_impl(data : BytesView) -> Int32? {
  for i in 0..<data.length() {
    if (data.unsafe_get(i).to_int() & 0x80) != 0 {
      return Some(i)
    }
  }
  None
}

///|
/// Precomputed lookup table for scanning arbitrary byte sets, inspired by
/// .NET `SearchValues<Byte>`.
pub struct SearchValues {
  priv table : FixedArray[Byte]
}

///|
/// Builds a `SearchValues` matcher containing every byte present in `needles`.
pub fn SearchValues::SearchValues(needles : BytesView) -> SearchValues {
  let table = FixedArray::make(256, b'\x00')
  for b in needles {
    table[b.to_int()] = b'\x01'
  }
  SearchValues::{ table, }
}

///|
/// Finds the first index in `haystack` matching any byte in this set in `O(n)`
/// time.
pub fn SearchValues::find_any(
  self : SearchValues,
  haystack : BytesView,
) -> Int32? {
  let table = self.table
  for i in 0..<haystack.length() {
    if table.unsafe_get(haystack.unsafe_get(i).to_int()) != b'\x00' {
      return Some(i)
    }
  }
  None
}

///|
/// Finds the first index in `haystack` that does not belong to this set in
/// `O(n)` time.
pub fn SearchValues::find_any_except(
  self : SearchValues,
  haystack : BytesView,
) -> Int32? {
  let table = self.table
  for i in 0..<haystack.length() {
    if table.unsafe_get(haystack.unsafe_get(i).to_int()) == b'\x00' {
      return Some(i)
    }
  }
  None
}

///|
fn find_bytes_multi(
  haystack : BytesView,
  needle : BytesView,
  hlen : Int32,
  nlen : Int32,
) -> Int32? {
  let first = needle.unsafe_get(0)
  let last = needle.unsafe_get(nlen - 1)
  let last_off = nlen - 1
  let limit = hlen - nlen + 1
  for i in 0..<limit {
    if haystack.unsafe_get(i) == first &&
      haystack.unsafe_get(i + last_off) == last &&
      bytes_match_inner(haystack, i, needle, nlen) {
      return Some(i)
    }
  }
  None
}
