///|
/// Precomputed SIMD lookup table for scanning arbitrary byte sets, inspired by
/// .NET `SearchValues<Byte>` and `simdjson` nibble classification.
///
/// For any pure ASCII byte set (`0x00..0x7F`), the 16-byte nibble lookup is
/// exact with zero false-positive verification; arbitrary full 8-bit sets fall
/// back to a 256-bit bitmap verification on candidate hits.
pub struct SearchValues {
  priv lo_lut : V128
  priv hi_lut : V128
  priv exact : FixedArray[UInt64]
  priv exact_lut : Bool
}

///|
/// Builds a `SearchValues` matcher for the bytes present in `needles`.
pub fn SearchValues::from_bytes(needles : BytesView) -> SearchValues {
  let exact = FixedArray::make(4, 0UL)
  let lo_arr = FixedArray::make(16, b'\x00')
  let hi_arr = FixedArray::make(16, b'\x00')
  for b in needles {
    let v = b.to_int()
    let word = v >> 6
    let bit = v & 63
    exact[word] = exact[word] | (1UL << bit)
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
    let bit_hit = (exact[b >> 6] & (1UL << (b & 63))) != 0UL
    if lut_hit != bit_hit {
      is_exact = false
      break
    }
  }
  SearchValues::{
    lo_lut: @simd_probe.load_fixed16(lo_arr, 0),
    hi_lut: @simd_probe.load_fixed16(hi_arr, 0),
    exact,
    exact_lut: is_exact,
  }
}

///|
/// Returns `true` if `b` belongs to this `SearchValues` set.
pub fn SearchValues::contains(self : SearchValues, b : Byte) -> Bool {
  let v = b.to_int()
  (self.exact[v >> 6] & (1UL << (v & 63))) != 0UL
}

///|
/// Finds the first index in `haystack` matching any byte in this set.
pub fn SearchValues::index_of_any(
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
  while i < len {
    if self.contains(haystack.unsafe_get(i)) {
      return Some(i)
    }
    i += 1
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
  while i < len {
    if !self.contains(haystack.unsafe_get(i)) {
      return Some(i)
    }
    i += 1
  }
  None
}
