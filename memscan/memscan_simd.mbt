// V128 SIMD byte scanning backend (`wasm`, `native`).
//
// SAFETY NOTE
// Every `@simd_probe.load_bytes_view16(view, off)` executes only when
// `off >= 0 && off + 16 <= view.length()`, and every scalar `unsafe_get` index
// is guarded by the loop range `0..<len` (or `0..<limit` with `last_off < nlen`).

///|
fn find_byte_impl(haystack : BytesView, needle : Byte) -> Int32? {
  let len = haystack.length()
  let mut i = 0
  if len >= 16 {
    let target = @simd_probe.splat_byte(needle)
    while i + 32 <= len {
      let e0 = @simd_probe.match_eq(
        @simd_probe.load_bytes_view16(haystack, i),
        target,
      )
      let e1 = @simd_probe.match_eq(
        @simd_probe.load_bytes_view16(haystack, i + 16),
        target,
      )
      if @simd_probe.high_bit_mask(@simd_probe.v128_or(e0, e1)) != 0U {
        let m0 = @simd_probe.high_bit_mask(e0)
        if m0 != 0U {
          return Some(i + m0.ctz())
        }
        return Some(i + 16 + @simd_probe.high_bit_mask(e1).ctz())
      }
      i += 32
    }
    if i + 16 <= len {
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
  while i + 32 <= len {
    let v0 = @simd_probe.load_bytes_view16(data, i)
    let v1 = @simd_probe.load_bytes_view16(data, i + 16)
    if @simd_probe.high_bit_mask(@simd_probe.v128_or(v0, v1)) != 0U {
      let m0 = @simd_probe.high_bit_mask(v0)
      if m0 != 0U {
        return Some(i + m0.ctz())
      }
      return Some(i + 16 + @simd_probe.high_bit_mask(v1).ctz())
    }
    i += 32
  }
  if i + 16 <= len {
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

// SearchValues strategy codes:
// 0 = empty set
// 1 = 1..=4 unique bytes (baseline SSE2/Wasm-SIMD `match_eq4_mask`, no swizzle)
// 2 = contiguous byte range [lo..=hi] (baseline SSE2 `match_range_mask`, no swizzle)
// 3 = general byte set (nibble-LUT `match_nibble_lut_mask`)

///|
/// Precomputed lookup table for scanning arbitrary byte sets, inspired by
/// .NET `SearchValues<Byte>` and `simdjson` nibble classification.
///
/// Uses SIMD strategy dispatch on `wasm` / `native` (empty fast path, 1–4 byte
/// parallel equality, contiguous range `[lo..=hi]`, or 4-bit nibble-LUT) and
/// 4x unrolled table lookups on `wasm-gc` / `js`.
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
  priv strategy : Int32
  priv v0 : V128
  priv v1 : V128
  priv v2 : V128
  priv v3 : V128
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
  let mut unique_count = 0
  let mut min_b = 256
  let mut max_b = -1
  let uniq = FixedArray::make(4, b'\x00')
  for b in needles {
    let v = b.to_int()
    if table[v] == b'\x00' {
      table[v] = b'\x01'
      if unique_count < 4 {
        uniq[unique_count] = b
      }
      unique_count += 1
      if v < min_b {
        min_b = v
      }
      if v > max_b {
        max_b = v
      }
      let lo = v & 0x0F
      let hi = (v >> 4) & 0x0F
      let mask = 1 << (hi & 7)
      lo_arr[lo] = (lo_arr[lo].to_int() | mask).to_byte()
      hi_arr[hi] = (hi_arr[hi].to_int() | mask).to_byte()
    }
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
  let zero = @simd_probe.splat_byte(b'\x00')
  let (strategy, v0, v1, v2, v3) = if unique_count == 0 {
    (0, zero, zero, zero, zero)
  } else if unique_count <= 4 {
    let s0 = @simd_probe.splat_byte(uniq[0])
    let s1 = if unique_count > 1 { @simd_probe.splat_byte(uniq[1]) } else { s0 }
    let s2 = if unique_count > 2 { @simd_probe.splat_byte(uniq[2]) } else { s0 }
    let s3 = if unique_count > 3 { @simd_probe.splat_byte(uniq[3]) } else { s0 }
    (1, s0, s1, s2, s3)
  } else if max_b - min_b + 1 == unique_count && max_b - min_b < 255 {
    let lo_splat = @simd_probe.splat_byte(min_b.to_byte())
    let limit_signed = @simd_probe.splat_byte(
      ((max_b - min_b + 1) ^ 0x80).to_byte(),
    )
    (2, lo_splat, limit_signed, zero, zero)
  } else {
    (3, zero, zero, zero, zero)
  }
  {
    strategy,
    v0,
    v1,
    v2,
    v3,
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
  guard self.strategy != 0 else { None }
  let len = haystack.length()
  let mut i = 0
  if len >= 16 {
    if self.strategy == 1 {
      let v0 = self.v0
      let v1 = self.v1
      let v2 = self.v2
      let v3 = self.v3
      while i + 16 <= len {
        let mask = @simd_probe.match_eq4_mask(
          @simd_probe.load_bytes_view16(haystack, i),
          v0,
          v1,
          v2,
          v3,
        )
        if mask != 0U {
          return Some(i + mask.ctz())
        }
        i += 16
      }
    } else if self.strategy == 2 {
      let lo_splat = self.v0
      let limit_splat = self.v1
      while i + 16 <= len {
        let mask = @simd_probe.match_range_mask(
          @simd_probe.load_bytes_view16(haystack, i),
          lo_splat,
          limit_splat,
        )
        if mask != 0U {
          return Some(i + mask.ctz())
        }
        i += 16
      }
    } else {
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
  guard self.strategy != 0 else { if len > 0 { Some(0) } else { None } }
  let mut i = 0
  if len >= 16 {
    if self.strategy == 1 {
      let v0 = self.v0
      let v1 = self.v1
      let v2 = self.v2
      let v3 = self.v3
      while i + 16 <= len {
        let non_match = @simd_probe.match_eq4_mask(
            @simd_probe.load_bytes_view16(haystack, i),
            v0,
            v1,
            v2,
            v3,
          ) ^
          0xFFFFU
        if non_match != 0U {
          return Some(i + non_match.ctz())
        }
        i += 16
      }
    } else if self.strategy == 2 {
      let lo_splat = self.v0
      let limit_splat = self.v1
      while i + 16 <= len {
        let non_match = @simd_probe.match_range_mask(
            @simd_probe.load_bytes_view16(haystack, i),
            lo_splat,
            limit_splat,
          ) ^
          0xFFFFU
        if non_match != 0U {
          return Some(i + non_match.ctz())
        }
        i += 16
      }
    } else if self.exact_lut {
      let lo_lut = self.lo_lut
      let hi_lut = self.hi_lut
      while i + 16 <= len {
        let non_match = @simd_probe.match_nibble_lut_mask(
            @simd_probe.load_bytes_view16(haystack, i),
            lo_lut,
            hi_lut,
          ) ^
          0xFFFFU
        if non_match != 0U {
          return Some(i + non_match.ctz())
        }
        i += 16
      }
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
      let mut mask = @simd_probe.match_both_eq_mask(
        @simd_probe.load_bytes_view16(haystack, i),
        v_first,
        @simd_probe.load_bytes_view16(haystack, i + last_off),
        v_last,
      )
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
