///|
/// Finds the first non-ASCII byte (`>= 0x80`) in `data`, or `None` if all bytes
/// are valid 7-bit ASCII.
pub fn find_non_ascii(data : BytesView) -> Int32? {
  let len = data.length()
  let mut i = 0
  while i + 16 <= len {
    let mask = @simd_probe.high_bit_mask(@simd_probe.load_bytes_view16(data, i))
    if mask != 0U {
      return Some(i + mask.ctz())
    }
    i += 16
  }
  while i < len {
    if (data.unsafe_get(i).to_int() & 0x80) != 0 {
      return Some(i)
    }
    i += 1
  }
  None
}

///|
/// Returns `true` if every byte in `data` is valid 7-bit ASCII (`<= 0x7F`).
pub fn is_valid_ascii(data : BytesView) -> Bool {
  find_non_ascii(data) is None
}
