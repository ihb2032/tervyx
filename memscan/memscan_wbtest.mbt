///|
test "differential parity between memscan and verified_core kernels" {
  // Build deterministic buffers across lengths 0..=66 to cross 16-byte SIMD
  // boundaries and test misaligned subviews.
  for len in 0..<=66 {
    let buf = FixedArray::makei(len, fn(i) {
      ((i * 37 + 11) % 95 + 32).to_byte()
    })
    let bytes = Bytes::from_array(buf)
    let view = bytes[:]
    for needle in [b' ', b'A', b'~', b'\x00', b'\xff'] {
      assert_eq(
        find_byte(view, needle),
        @verified_core.find_byte_verified(view, needle),
      )
      assert_eq(
        rfind_byte(view, needle),
        @verified_core.rfind_byte_verified(view, needle),
      )
    }
    assert_eq(
      find_byte2(view, b'A', b'Z'),
      @verified_core.find_byte2_verified(view, b'A', b'Z'),
    )
    assert_eq(
      find_byte3(view, b'!', b'?', b'@'),
      @verified_core.find_byte3_verified(view, b'!', b'?', b'@'),
    )
    assert_eq(
      is_valid_ascii(view),
      @verified_core.is_valid_ascii_verified(view),
    )
    if len >= 5 {
      let sub = bytes[3:len - 1]
      assert_eq(
        find_byte(sub, b'A'),
        @verified_core.find_byte_verified(sub, b'A'),
      )
      assert_eq(
        rfind_byte(sub, b'A'),
        @verified_core.rfind_byte_verified(sub, b'A'),
      )
      assert_eq(
        is_valid_ascii(sub),
        @verified_core.is_valid_ascii_verified(sub),
      )
    }
  }
  // Non-ASCII parity across SIMD and scalar tail positions.
  for pos in 0..<36 {
    let arr = FixedArray::make(36, b'a')
    arr[pos] = b'\x80'
    let bytes = Bytes::from_array(arr)
    assert_eq(
      is_valid_ascii(bytes),
      @verified_core.is_valid_ascii_verified(bytes),
    )
  }
}
