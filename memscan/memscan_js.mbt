///|
fn find_byte_impl(haystack : BytesView, needle : Byte) -> Int32? {
  let len = haystack.length()
  for i in 0..<len {
    if haystack.unsafe_get(i) == needle {
      return Some(i)
    }
  }
  None
}

///|
fn rfind_byte_impl(haystack : BytesView, needle : Byte) -> Int32? {
  let mut i = haystack.length()
  while i > 0 {
    i -= 1
    if haystack.unsafe_get(i) == needle {
      return Some(i)
    }
  }
  None
}

///|
fn find_byte2_impl(haystack : BytesView, b1 : Byte, b2 : Byte) -> Int32? {
  let len = haystack.length()
  for i in 0..<len {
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
  let len = haystack.length()
  for i in 0..<len {
    let c = haystack.unsafe_get(i)
    if c == b1 || c == b2 || c == b3 {
      return Some(i)
    }
  }
  None
}

///|
fn count_byte_impl(haystack : BytesView, needle : Byte) -> Int32 {
  let len = haystack.length()
  let mut count = 0
  for i in 0..<len {
    if haystack.unsafe_get(i) == needle {
      count += 1
    }
  }
  count
}

///|
fn find_non_ascii_impl(data : BytesView) -> Int32? {
  let len = data.length()
  for i in 0..<len {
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
/// Builds a `SearchValues` matcher for the bytes present in `needles`.
pub fn SearchValues::from_bytes(needles : BytesView) -> SearchValues {
  let table = FixedArray::make(256, b'\x00')
  for b in needles {
    table[b.to_int()] = b'\x01'
  }
  SearchValues::{ table, }
}

///|
/// Finds the first index in `haystack` matching any byte in this set.
pub fn SearchValues::index_of_any(
  self : SearchValues,
  haystack : BytesView,
) -> Int32? {
  let len = haystack.length()
  let table = self.table
  for i in 0..<len {
    if table.unsafe_get(haystack.unsafe_get(i).to_int()) != b'\x00' {
      return Some(i)
    }
  }
  None
}

///|
/// Finds the first index in `haystack` that does NOT belong to this set.
pub fn SearchValues::index_of_any_except(
  self : SearchValues,
  haystack : BytesView,
) -> Int32? {
  let len = haystack.length()
  let table = self.table
  for i in 0..<len {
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
