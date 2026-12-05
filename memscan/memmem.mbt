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
/// Finds the first index of `needle` inside `haystack` using SIMD first+last
/// byte filtering. Returns `Some(0)` for an empty `needle`.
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
  while i < limit {
    if haystack.unsafe_get(i) == first &&
      haystack.unsafe_get(i + last_off) == last &&
      bytes_match_inner(haystack, i, needle, nlen) {
      return Some(i)
    }
    i += 1
  }
  None
}
