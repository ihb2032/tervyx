///|
/// Finds the first index of `needle` in `haystack` using 16-byte `V128` SIMD scanning.
pub fn find_byte(haystack : BytesView, needle : Byte) -> Int32? {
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
  while i < len {
    if haystack.unsafe_get(i) == needle {
      return Some(i)
    }
    i += 1
  }
  None
}

///|
/// Finds the last index of `needle` in `haystack` using 16-byte `V128` SIMD scanning.
pub fn rfind_byte(haystack : BytesView, needle : Byte) -> Int32? {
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
  while i > 0 {
    i -= 1
    if haystack.unsafe_get(i) == needle {
      return Some(i)
    }
  }
  None
}

///|
/// Finds the first index of either `b1` or `b2` in `haystack`.
pub fn find_byte2(haystack : BytesView, b1 : Byte, b2 : Byte) -> Int32? {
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
  while i < len {
    let c = haystack.unsafe_get(i)
    if c == b1 || c == b2 {
      return Some(i)
    }
    i += 1
  }
  None
}

///|
/// Finds the first index of `b1`, `b2`, or `b3` in `haystack`.
pub fn find_byte3(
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
  while i < len {
    let c = haystack.unsafe_get(i)
    if c == b1 || c == b2 || c == b3 {
      return Some(i)
    }
    i += 1
  }
  None
}

///|
/// Counts occurrences of `needle` in `haystack` using 16-byte `V128` SIMD scanning.
pub fn count_byte(haystack : BytesView, needle : Byte) -> Int32 {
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
  while i < len {
    if haystack.unsafe_get(i) == needle {
      count += 1
    }
    i += 1
  }
  count
}
