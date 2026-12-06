///|
fn next_u64(state : Ref[UInt64]) -> UInt64 {
  // Deterministic SplitMix64 generator for differential tests.
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
fn scalar_match_byte(
  buf : FixedArray[Byte],
  offset : Int32,
  tag : Byte,
) -> UInt32 {
  let mut mask = 0U
  for i in 0..<16 {
    if buf[offset + i] == tag {
      mask = mask | (1U << i)
    }
  }
  mask
}

///|
fn scalar_match_empty_or_deleted(
  buf : FixedArray[Byte],
  offset : Int32,
) -> UInt32 {
  let mut mask = 0U
  for i in 0..<16 {
    let b = buf[offset + i]
    if b == CTRL_EMPTY || b == CTRL_DELETED {
      mask = mask | (1U << i)
    }
  }
  mask
}

///|
fn scalar_match_full(buf : FixedArray[Byte], offset : Int32) -> UInt32 {
  let mut mask = 0U
  for i in 0..<16 {
    if (buf[offset + i].to_int() & 0x80) == 0 {
      mask = mask | (1U << i)
    }
  }
  mask
}

///|
test "group16 differential against scalar on all control-byte states" {
  let state = Ref(0x123456789ABCDEF0UL)
  let buf = FixedArray::make(48, b'\x00')
  // Deterministic edge pattern covering EMPTY, DELETED, SENTINEL, 0x00, 0x7F, H2 tags.
  let palette : FixedArray[Byte] = [
    CTRL_EMPTY,
    CTRL_DELETED,
    CTRL_SENTINEL,
    b'\x00',
    b'\x01',
    b'\x42',
    b'\x7E',
    b'\x7F',
  ]
  for trial in 0..<300 {
    for i in 0..<48 {
      let r = next_u64(state)
      buf[i] = if (r & 1UL) == 0UL {
        palette[(r >> 1).to_int() & 7]
      } else {
        (r & 0x7FUL).to_byte()
      }
    }
    let offset = trial % 32
    let tag = (next_u64(state) & 0x7FUL).to_byte()
    assert_eq(
      match_byte16(buf, offset, tag),
      scalar_match_byte(buf, offset, tag),
    )
    assert_eq(
      match_byte_and_empty16(buf, offset, tag),
      scalar_match_byte(buf, offset, tag) |
      (scalar_match_byte(buf, offset, CTRL_EMPTY) << 16),
    )
    assert_eq(
      match_empty16(buf, offset),
      scalar_match_byte(buf, offset, CTRL_EMPTY),
    )
    assert_eq(
      match_empty_or_deleted16(buf, offset),
      scalar_match_empty_or_deleted(buf, offset),
    )
    assert_eq(match_full16(buf, offset), scalar_match_full(buf, offset))
  }
}

///|
test "scan16 differential against scalar across BytesView and FixedArray offsets" {
  let state = Ref(0xCAFEBABE00112233UL)
  let raw = FixedArray::make(64, b'\x00')
  for i in 0..<64 {
    raw[i] = (next_u64(state) & 0xFFUL).to_byte()
  }
  let bytes = Bytes::from_array(raw)
  let lo_lut_arr = FixedArray::make(16, b'\x00')
  let hi_lut_arr = FixedArray::make(16, b'\x00')
  // Mark a few specific byte classes in the nibble LUT:
  // class 0 (bit 0): 0x22 ('"'), 0x5C ('\\'), 0x0A ('\n')
  // class 1 (bit 1): 0x0D ('\r'), 0x2C (',')
  let targets : FixedArray[(Byte, Byte)] = [
    (b'\x22', b'\x01'),
    (b'\x5C', b'\x01'),
    (b'\x0A', b'\x01'),
    (b'\x0D', b'\x02'),
    (b'\x2C', b'\x02'),
  ]
  for pair in targets {
    let (b, bit) = pair
    let lo = b.to_int() & 0x0F
    let hi = (b.to_int() >> 4) & 0x0F
    lo_lut_arr[lo] = (lo_lut_arr[lo].to_int() | bit.to_int()).to_byte()
    hi_lut_arr[hi] = (hi_lut_arr[hi].to_int() | bit.to_int()).to_byte()
  }
  let lo_lut = load_fixed16(lo_lut_arr, 0)
  let hi_lut = load_fixed16(hi_lut_arr, 0)
  for slice_start in 0..<17 {
    let view = bytes[slice_start:]
    for off in 0..<=(view.length() - 16) {
      let v_view = load_bytes_view16(view, off)
      let v_fixed = load_fixed16(raw, slice_start + off)
      assert_eq(v_view, v_fixed)
      let b1 = raw[slice_start + off]
      let b2 = raw[slice_start + off + 7]
      let b3 = raw[slice_start + off + 15]
      let b4 = raw[slice_start + off + 3]
      let s1 = splat_byte(b1)
      let s2 = splat_byte(b2)
      let s3 = splat_byte(b3)
      let s4 = splat_byte(b4)
      let lo_splat = splat_byte(b'0')
      let limit_splat = splat_byte(
        ((b'9'.to_int() - b'0'.to_int() + 1) ^ 0x80).to_byte(),
      )
      let mut exp1 = 0U
      let mut exp2 = 0U
      let mut exp3 = 0U
      let mut exp4 = 0U
      let mut exp_rng = 0U
      let mut exp_hi = 0U
      let mut exp_lut = 0U
      for k in 0..<16 {
        let cur = raw[slice_start + off + k]
        if cur == b1 {
          exp1 = exp1 | (1U << k)
        }
        if cur == b1 || cur == b2 {
          exp2 = exp2 | (1U << k)
        }
        if cur == b1 || cur == b2 || cur == b3 {
          exp3 = exp3 | (1U << k)
        }
        if cur == b1 || cur == b2 || cur == b3 || cur == b4 {
          exp4 = exp4 | (1U << k)
        }
        if cur >= b'0' && cur <= b'9' {
          exp_rng = exp_rng | (1U << k)
        }
        if (cur.to_int() & 0x80) != 0 {
          exp_hi = exp_hi | (1U << k)
        }
        let lo = cur.to_int() & 0x0F
        let hi = (cur.to_int() >> 4) & 0x0F
        if (lo_lut_arr[lo].to_int() & hi_lut_arr[hi].to_int()) != 0 {
          exp_lut = exp_lut | (1U << k)
        }
      }
      assert_eq(match_eq_mask(v_view, s1), exp1)
      assert_eq(
        high_bit_mask(v128_or(match_eq(v_view, s1), match_eq(v_view, s2))),
        exp2,
      )
      assert_eq(match_both_eq_mask(v_view, s1, v_view, s1), exp1)
      assert_eq(match_eq2_mask(v_view, s1, s2), exp2)
      assert_eq(match_eq3_mask(v_view, s1, s2, s3), exp3)
      assert_eq(match_eq4_mask(v_view, s1, s2, s3, s4), exp4)
      assert_eq(match_range_mask(v_view, lo_splat, limit_splat), exp_rng)
      assert_eq(high_bit_mask(v_view), exp_hi)
      assert_eq(match_nibble_lut_mask(v_view, lo_lut, hi_lut), exp_lut)
    }
  }
}
