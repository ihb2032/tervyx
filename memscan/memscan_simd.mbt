///|
fn find_byte_impl(haystack : BytesView, needle : Byte) -> Int32? {
  let len = haystack.length()
  let mut i = 0
  if len >= 16 {
    let target = @simd_probe.splat_byte(needle)
    while i + 16 <= len {
      let mask = @simd_probe.match_eq_mask(
        @simd_probe.load_bytes_view16(haystack, i),
        target,
      )
      if mask != 0U {
        return Some(i + mask.ctz())
      }
      i += 16
    }
  }
  for j in i..<len {
    if haystack.unsafe_get(j) == needle {
      return Some(j)
    }
  }
  None
}

///|
fn rfind_byte_impl(haystack : BytesView, needle : Byte) -> Int32? {
  let mut i = haystack.length()
  if i >= 16 {
    let target = @simd_probe.splat_byte(needle)
    while i >= 16 {
      let base = i - 16
      let mask = @simd_probe.match_eq_mask(
        @simd_probe.load_bytes_view16(haystack, base),
        target,
      )
      if mask != 0U {
        return Some(base + (31 - mask.clz()))
      }
      i = base
    }
  }
  for j in i>..0 {
    if haystack.unsafe_get(j) == needle {
      return Some(j)
    }
  }
  None
}

///|
fn find_byte2_impl(haystack : BytesView, b1 : Byte, b2 : Byte) -> Int32? {
  let len = haystack.length()
  let mut i = 0
  if len >= 16 {
    let n1 = @simd_probe.splat_byte(b1)
    let n2 = @simd_probe.splat_byte(b2)
    while i + 16 <= len {
      let mask = @simd_probe.match_eq2_mask(
        @simd_probe.load_bytes_view16(haystack, i),
        n1,
        n2,
      )
      if mask != 0U {
        return Some(i + mask.ctz())
      }
      i += 16
    }
  }
  for j in i..<len {
    let c = haystack.unsafe_get(j)
    if c == b1 || c == b2 {
      return Some(j)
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
  let mut i = 0
  if len >= 16 {
    let n1 = @simd_probe.splat_byte(b1)
    let n2 = @simd_probe.splat_byte(b2)
    let n3 = @simd_probe.splat_byte(b3)
    while i + 16 <= len {
      let mask = @simd_probe.match_eq3_mask(
        @simd_probe.load_bytes_view16(haystack, i),
        n1,
        n2,
        n3,
      )
      if mask != 0U {
        return Some(i + mask.ctz())
      }
      i += 16
    }
  }
  for j in i..<len {
    let c = haystack.unsafe_get(j)
    if c == b1 || c == b2 || c == b3 {
      return Some(j)
    }
  }
  None
}

///|
fn count_byte_impl(haystack : BytesView, needle : Byte) -> Int32 {
  let len = haystack.length()
  let mut count = 0
  let mut i = 0
  if len >= 16 {
    let target = @simd_probe.splat_byte(needle)
    while i + 16 <= len {
      let mask = @simd_probe.match_eq_mask(
        @simd_probe.load_bytes_view16(haystack, i),
        target,
      )
      count += mask.popcnt()
      i += 16
    }
  }
  for j in i..<len {
    if haystack.unsafe_get(j) == needle {
      count += 1
    }
  }
  count
}

///|
fn find_all_byte_into_impl(
  haystack : BytesView,
  needle : Byte,
  dst : Array[Int32],
) -> Unit {
  let len = haystack.length()
  let mut i = 0
  if len >= 16 {
    let target = @simd_probe.splat_byte(needle)
    while i + 16 <= len {
      let mut mask = @simd_probe.match_eq_mask(
        @simd_probe.load_bytes_view16(haystack, i),
        target,
      )
      while mask != 0U {
        dst.push(i + mask.ctz())
        mask = mask & (mask - 1U)
      }
      i += 16
    }
  }
  for j in i..<len {
    if haystack.unsafe_get(j) == needle {
      dst.push(j)
    }
  }
}

///|
fn find_non_ascii_impl(data : BytesView) -> Int32? {
  let len = data.length()
  let mut i = 0
  while i + 16 <= len {
    let mask = @simd_probe.high_bit_mask(@simd_probe.load_bytes_view16(data, i))
    if mask != 0U {
      return Some(i + mask.ctz())
    }
    i += 16
  }
  for j in i..<len {
    if (data.unsafe_get(j).to_int() & 0x80) != 0 {
      return Some(j)
    }
  }
  None
}

///|
/// Precomputed lookup table for scanning arbitrary byte sets, inspired by
/// .NET `SearchValues<Byte>` and `simdjson` nibble classification.
///
/// For any pure ASCII byte set (`0x00..0x7F`), the two 16-byte nibble lookup
/// tables are exact with zero false-positive verification on SIMD targets.
///
/// # Example
/// ```mbt check
/// test {
///   let delims = @memscan.SearchValues(b"\"\\\r\n")
///   debug_inspect(delims.find_any(b"plain text\nnext"), content="Some(10)")
///   debug_inspect(delims.find_any_except(b"\r\n\"ok"), content="Some(3)")
/// }
/// ```
pub struct SearchValues {
  priv lo_lut : V128
  priv hi_lut : V128
  priv table : FixedArray[Byte]
  priv exact_lut : Bool
}

///|
/// Builds a `SearchValues` matcher containing every byte present in `needles`.
pub fn SearchValues::SearchValues(needles : BytesView) -> SearchValues {
  let table = FixedArray::make(256, b'\x00')
  let lo_arr = FixedArray::make(16, b'\x00')
  let hi_arr = FixedArray::make(16, b'\x00')
  for b in needles {
    let v = b.to_int()
    table[v] = b'\x01'
    let lo = v & 0x0F
    let hi = (v >> 4) & 0x0F
    let mask = 1 << (hi & 7)
    lo_arr[lo] = (lo_arr[lo].to_int() | mask).to_byte()
    hi_arr[hi] = (hi_arr[hi].to_int() | mask).to_byte()
  }
  let mut is_exact = true
  for b in 0..<256 {
    let lo = b & 0x0F
    let hi = (b >> 4) & 0x0F
    let lut_hit = (lo_arr[lo].to_int() & hi_arr[hi].to_int()) != 0
    let bit_hit = table[b] != b'\x00'
    if lut_hit != bit_hit {
      is_exact = false
      break
    }
  }
  SearchValues::{
    lo_lut: @simd_probe.load_fixed16(lo_arr, 0),
    hi_lut: @simd_probe.load_fixed16(hi_arr, 0),
    table,
    exact_lut: is_exact,
  }
}

///|
/// Finds the first index in `haystack` matching any byte in this set in `O(n)`
/// time.
pub fn SearchValues::find_any(
  self : SearchValues,
  haystack : BytesView,
) -> Int32? {
  let len = haystack.length()
  let mut i = 0
  if len >= 16 {
    let lo_lut = self.lo_lut
    let hi_lut = self.hi_lut
    if self.exact_lut {
      while i + 16 <= len {
        let mask = @simd_probe.match_nibble_lut_mask(
          @simd_probe.load_bytes_view16(haystack, i),
          lo_lut,
          hi_lut,
        )
        if mask != 0U {
          return Some(i + mask.ctz())
        }
        i += 16
      }
    } else {
      while i + 16 <= len {
        let mut mask = @simd_probe.match_nibble_lut_mask(
          @simd_probe.load_bytes_view16(haystack, i),
          lo_lut,
          hi_lut,
        )
        while mask != 0U {
          let lane = mask.ctz()
          if self.contains(haystack.unsafe_get(i + lane)) {
            return Some(i + lane)
          }
          mask = mask & (mask - 1U)
        }
        i += 16
      }
    }
  }
  for j in i..<len {
    if self.contains(haystack.unsafe_get(j)) {
      return Some(j)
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
  let len = haystack.length()
  let mut i = 0
  if len >= 16 && self.exact_lut {
    let lo_lut = self.lo_lut
    let hi_lut = self.hi_lut
    while i + 16 <= len {
      let mask = @simd_probe.match_nibble_lut_mask(
        @simd_probe.load_bytes_view16(haystack, i),
        lo_lut,
        hi_lut,
      )
      let non_match = mask ^ 0xFFFFU
      if non_match != 0U {
        return Some(i + non_match.ctz())
      }
      i += 16
    }
  }
  for j in i..<len {
    if !self.contains(haystack.unsafe_get(j)) {
      return Some(j)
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
  let mut i = 0
  if limit >= 16 {
    let v_first = @simd_probe.splat_byte(first)
    let v_last = @simd_probe.splat_byte(last)
    while i + 16 <= limit {
      let m1 = @simd_probe.match_eq_mask(
        @simd_probe.load_bytes_view16(haystack, i),
        v_first,
      )
      let m2 = @simd_probe.match_eq_mask(
        @simd_probe.load_bytes_view16(haystack, i + last_off),
        v_last,
      )
      let mut mask = m1 & m2
      while mask != 0U {
        let lane = mask.ctz()
        let pos = i + lane
        if bytes_match_inner(haystack, pos, needle, nlen) {
          return Some(pos)
        }
        mask = mask & (mask - 1U)
      }
      i += 16
    }
  }
  for j in i..<limit {
    if haystack.unsafe_get(j) == first &&
      haystack.unsafe_get(j + last_off) == last &&
      bytes_match_inner(haystack, j, needle, nlen) {
      return Some(j)
    }
  }
  None
}
