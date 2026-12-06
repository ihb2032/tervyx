///|
fn next_rng(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
fn naive_find_byte(bs : BytesView, target : Byte) -> Int32? {
  for i in 0..<bs.length() {
    if bs[i] == target {
      return Some(i)
    }
  }
  None
}

///|
fn naive_rfind_byte(bs : BytesView, target : Byte) -> Int32? {
  let mut i = bs.length()
  while i > 0 {
    i -= 1
    if bs[i] == target {
      return Some(i)
    }
  }
  None
}

///|
fn naive_find_byte2(bs : BytesView, b1 : Byte, b2 : Byte) -> Int32? {
  for i in 0..<bs.length() {
    if bs[i] == b1 || bs[i] == b2 {
      return Some(i)
    }
  }
  None
}

///|
fn naive_find_byte3(bs : BytesView, b1 : Byte, b2 : Byte, b3 : Byte) -> Int32? {
  for i in 0..<bs.length() {
    if bs[i] == b1 || bs[i] == b2 || bs[i] == b3 {
      return Some(i)
    }
  }
  None
}

///|
fn naive_count_byte(bs : BytesView, target : Byte) -> Int32 {
  let mut c = 0
  for b in bs {
    if b == target {
      c += 1
    }
  }
  c
}

///|
fn naive_find_bytes(h : BytesView, n : BytesView) -> Int32? {
  if n.length() == 0 {
    return Some(0)
  }
  if n.length() > h.length() {
    return None
  }
  for i in 0..<(h.length() - n.length() + 1) {
    let mut ok = true
    for j in 0..<n.length() {
      if h[i + j] != n[j] {
        ok = false
        break
      }
    }
    if ok {
      return Some(i)
    }
  }
  None
}

///|
test "memchr family differential across lengths and unaligned offsets" {
  let rng = Ref(0x1122334455667788UL)
  let raw = FixedArray::makei(160, fn(_) { (next_rng(rng) & 0x3FUL).to_byte() })
  let bytes = Bytes::from_array(raw)
  let lengths = [0, 1, 2, 7, 15, 16, 17, 31, 32, 33, 47, 48, 63, 64, 65, 128]
  for len in lengths {
    for off in [0, 1, 5, 15, 16, 17] {
      let view = bytes[off:off + len]
      for needle in [b'\x00', b'\x15', b'\x3F', b'\xFF'] {
        assert_eq(
          @memscan.find_byte(view, needle),
          naive_find_byte(view, needle),
        )
        assert_eq(
          @memscan.rfind_byte(view, needle),
          naive_rfind_byte(view, needle),
        )
        assert_eq(
          @memscan.count_byte(view, needle),
          naive_count_byte(view, needle),
        )
        let all_got : Array[Int32] = []
        @memscan.find_all_byte_into(view, needle, all_got)
        let all_exp : Array[Int32] = []
        for idx in 0..<view.length() {
          if view[idx] == needle {
            all_exp.push(idx)
          }
        }
        assert_eq(all_got, all_exp)
      }
      assert_eq(
        @memscan.find_byte2(view, b'\x10', b'\x20'),
        naive_find_byte2(view, b'\x10', b'\x20'),
      )
      assert_eq(
        @memscan.find_byte2(view, b'\xFE', b'\xFF'),
        naive_find_byte2(view, b'\xFE', b'\xFF'),
      )
      assert_eq(
        @memscan.find_byte3(view, b'\x05', b'\x19', b'\x33'),
        naive_find_byte3(view, b'\x05', b'\x19', b'\x33'),
      )
      assert_eq(
        @memscan.find_byte3(view, b'\xFD', b'\xFE', b'\xFF'),
        naive_find_byte3(view, b'\xFD', b'\xFE', b'\xFF'),
      )
    }
  }
}

///|
test "ascii differential checks across lengths and positions" {
  let base = FixedArray::make(64, b'a')
  for len in [0, 1, 15, 16, 17, 31, 32, 33, 64] {
    let b = Bytes::from_array(FixedArray::makei(len, fn(i) { base[i] }))
    assert_true(@memscan.is_valid_ascii(b))
    assert_eq(@memscan.find_non_ascii(b), None)
    for pos in 0..<len {
      let arr = FixedArray::make(len, b'x')
      arr[pos] = b'\x80'
      let dirty = Bytes::from_array(arr)
      assert_false(@memscan.is_valid_ascii(dirty))
      assert_eq(@memscan.find_non_ascii(dirty), Some(pos))
    }
  }
}

///|
test "SearchValues differential for exact ASCII and aliasing 8-bit sets" {
  // Pure ASCII set (exact_lut == true).
  let json_sv = @memscan.SearchValues(b"\"\\\r\n")
  assert_true(json_sv.contains(b'"'))
  assert_true(json_sv.contains(b'\\'))
  assert_false(json_sv.contains(b'a'))
  assert_false(json_sv.contains(b'\xFF'))

  // Aliasing 8-bit set (0x01 and 0x82 share nibble bits causing 0x02 / 0x81 false-positive candidates in LUT).
  let alias_sv = @memscan.SearchValues(b"\x01\x82")
  assert_true(alias_sv.contains(b'\x01'))
  assert_true(alias_sv.contains(b'\x82'))
  assert_false(alias_sv.contains(b'\x02'))
  assert_false(alias_sv.contains(b'\x81'))

  // Empty set.
  let empty_sv = @memscan.SearchValues(b"")
  assert_eq(empty_sv.find_any(b"0123456789abcdef0123"), None)
  assert_eq(empty_sv.find_any_except(b"0123456789abcdef0123"), Some(0))
  assert_eq(empty_sv.find_any_except(b""), None)

  // 1-byte, 2-byte, 3-byte (with duplicates), contiguous range, exact 5+ ASCII,
  // and aliasing 5+ 8-bit sets covering every SearchValues dispatch strategy.
  let one_sv = @memscan.SearchValues(b"aa")
  let ab_sv = @memscan.SearchValues(b"ab")
  let three_sv = @memscan.SearchValues(b"abc")
  let digit_sv = @memscan.SearchValues(b"0123456789")
  let vowel_sv = @memscan.SearchValues(b"aeiouAEIOU")
  let alias5_sv = @memscan.SearchValues(b"\x01\x82\x03\x84\x05")
  assert_eq(ab_sv.find_any_except(b"abababababababababab"), None)
  assert_eq(ab_sv.find_any_except(b"abababababababababX"), Some(18))
  assert_eq(ab_sv.find_any_except(b"abababXabababababab"), Some(6))
  assert_eq(digit_sv.find_any(b"xxxxxxxxxxxxxxxxxxxxxxxx7yyy"), Some(24))
  assert_eq(digit_sv.find_any(b"xxxxxxxxxxxxxxxxxxxxxxxxxxxx"), None)
  assert_eq(digit_sv.find_any_except(b"01234567890123456789"), None)
  assert_eq(digit_sv.find_any_except(b"012345678901234567X9"), Some(18))
  assert_eq(digit_sv.find_any_except(b"01234X67890123456789"), Some(5))
  assert_eq(vowel_sv.find_any(b"bcdfghjklmnpqrstvwxyzE"), Some(21))
  assert_eq(vowel_sv.find_any(b"bcdfghjklmnpqrstvwxyz"), None)
  assert_eq(vowel_sv.find_any_except(b"aeiouAEIOUaeiouAEIOU"), None)
  assert_eq(vowel_sv.find_any_except(b"aeiouAEIOUaeiouAEIOX"), Some(19))
  assert_eq(vowel_sv.find_any_except(b"aeiouXAEIOUaeiouAEIO"), Some(5))
  assert_eq(alias5_sv.find_any(b"zzzzzzzzzzzzzzzz\x02\x81\x82z"), Some(18))
  assert_eq(alias5_sv.find_any(b"zzzzzzzzzzzzzzzz\x02\x81zz"), None)

  let rng = Ref(0xABCDEF0123456789UL)
  for
    sv in [
      json_sv, alias_sv, one_sv, ab_sv, three_sv, digit_sv, vowel_sv, alias5_sv,
    ] {
    for len in [0, 1, 7, 15, 16, 17, 32, 48, 65] {
      let arr = FixedArray::makei(len, fn(_) {
        let r = next_rng(rng)
        // Bias towards candidate bytes (including aliasing bytes 0x02 / 0x81).
        match (r & 15UL).to_int() {
          0 => b'"'
          1 => b'\x02'
          2 => b'\x81'
          3 => b'\x82'
          4 => b'a'
          5 => b'b'
          _ => (r >> 4).to_int().to_byte()
        }
      })
      let bs = Bytes::from_array(arr)
      let mut exp_any : Int32? = None
      let mut exp_exc : Int32? = None
      for idx in 0..<len {
        let hit = sv.contains(bs[idx])
        if hit && exp_any is None {
          exp_any = Some(idx)
        }
        if !hit && exp_exc is None {
          exp_exc = Some(idx)
        }
      }
      assert_eq(sv.find_any(bs), exp_any)
      assert_eq(sv.find_any_except(bs), exp_exc)
    }
  }
}

///|
test "find_bytes (memmem) differential across patterns, collisions, and lengths" {
  assert_eq(@memscan.find_bytes(b"hello", b""), Some(0))
  assert_eq(@memscan.find_bytes(b"hi", b"hello"), None)
  assert_eq(@memscan.find_bytes(b"hello", b"l"), Some(2))

  // First+last byte collision inside SIMD loop ("aXXb" vs "aYYb").
  let h = b"aXXb_aXXb_aXXb_aXXb_aXXb_aYYb_tail"
  assert_eq(@memscan.find_bytes(h, b"aYYb"), Some(25))
  assert_eq(@memscan.find_bytes(h, b"aZZb"), None)

  // Randomized differential test on small alphabet to force heavy partial matches.
  let rng = Ref(0x9988776655443322UL)
  let alphabet : FixedArray[Byte] = [b'a', b'b', b'c']
  for _ in 0..<200 {
    let hlen = (next_rng(rng) % 80UL).to_int()
    let nlen = (next_rng(rng) % 10UL).to_int()
    let hay = Bytes::from_array(
      FixedArray::makei(hlen, fn(_) { alphabet[(next_rng(rng) % 3UL).to_int()] }),
    )
    let ned = Bytes::from_array(
      FixedArray::makei(nlen, fn(_) { alphabet[(next_rng(rng) % 3UL).to_int()] }),
    )
    assert_eq(@memscan.find_bytes(hay, ned), naive_find_bytes(hay, ned))
  }
}
