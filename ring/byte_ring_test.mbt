///|
test "byte_ring zero and negative capacity" {
  let a = @ring.ByteRing(0)
  let b = @ring.ByteRing(-8)
  assert_eq(a.capacity(), 0)
  assert_eq(b.capacity(), 0)
  assert_eq(a.length(), 0)
  assert_eq(a.remaining_capacity(), 0)
  assert_true(a.is_empty())
  assert_true(a.is_full())
  assert_false(a.try_write_byte(b'x'))
  assert_eq(a.write_overwrite_byte(b'y'), Some(b'y'))
  assert_eq(a.read_byte(), None)
  assert_eq(a.peek_byte(0), None)
  assert_eq(a.write_bytes(b"abc"), 0)
  assert_eq(a.write_overwrite(b""), 0)
  assert_eq(a.write_overwrite(b"abc"), 3)
  let out = FixedArray::make(4, b'\x00')
  assert_eq(a.peek_into(out), 0)
  assert_eq(a.read_into(out), 0)
  assert_eq(a.skip(5), 0)
  assert_eq(a.skip(-1), 0)
  assert_eq(a.read_bytes(4), b"")
  assert_eq(a.read_bytes(0), b"")
  assert_eq(a.to_bytes(), b"")
  assert_eq(a.find_byte(b'a'), None)
  assert_eq(a.find_byte2(b'a', b'b'), None)
  let sv = @memscan.SearchValues(b"ab")
  assert_eq(a.find_any(sv), None)
  assert_eq(a.count_byte(b'a'), 0)
  assert_true(a.is_valid_ascii())
  assert_eq(a.read_until(b'\n'), None)
  let dst : Array[Byte] = []
  assert_false(a.read_until_into(b'\n', dst))
  a.append_to(dst)
  a.drain_into(dst)
  assert_eq(dst, [])
  assert_eq(a.iter().to_array(), [])
  assert_eq(a, b)
  debug_inspect(a, content="<ByteRing: <Bytes: []>>")
}

///|
test "byte_ring constructors single byte and bulk read write" {
  let full = b"0123456789"
  let sub = full[2:8] // b"234567"
  let br1 = @ring.ByteRing::from_bytes(sub)
  assert_eq(br1.capacity(), 6)
  assert_eq(br1.to_bytes(), b"234567")

  let br2 = @ring.ByteRing::from_bytes(sub, capacity=3)
  assert_eq(br2.capacity(), 3)
  assert_eq(br2.to_bytes(), b"567")

  let br3 = @ring.ByteRing::from_bytes(sub, capacity=10)
  assert_eq(br3.capacity(), 10)
  assert_eq(br3.remaining_capacity(), 4)
  assert_eq(br3.to_bytes(), b"234567")

  let br4 = @ring.ByteRing::from_bytes(sub, capacity=0)
  assert_eq(br4.capacity(), 0)
  assert_eq(br4.to_bytes(), b"")

  // Single-byte backpressure and overwrite on non-pow2 capacity
  let sb = @ring.ByteRing(3)
  assert_true(sb.try_write_byte(b'a'))
  assert_true(sb.try_write_byte(b'b'))
  assert_true(sb.try_write_byte(b'c'))
  assert_false(sb.try_write_byte(b'd'))
  assert_eq(sb.peek_byte(-1), None)
  assert_eq(sb.peek_byte(0), Some(b'a'))
  assert_eq(sb.peek_byte(2), Some(b'c'))
  assert_eq(sb.peek_byte(3), None)
  assert_eq(sb.write_overwrite_byte(b'd'), Some(b'a'))
  assert_eq(sb.read_byte(), Some(b'b'))
  assert_eq(sb.write_overwrite_byte(b'e'), None)
  assert_eq(sb.to_bytes(), b"cde")
  sb.clear()
  assert_true(sb.is_empty())
  assert_eq(sb.read_byte(), None)
}

///|
test "byte_ring wrapped bulk write overwrite peek read skip export" {
  let br = @ring.ByteRing(6)
  // Advance head to 4 so subsequent 6-byte write wraps across phys_cap = 8.
  assert_eq(br.write_bytes(b"pppp"), 4)
  assert_eq(br.skip(4), 4)
  assert_eq(br.write_bytes(b"abcdef"), 6)
  assert_eq(br.write_bytes(b"zz"), 0)
  assert_eq(br.to_bytes(), b"abcdef")

  // peek_into & read_into with bounds clamping and wrapping
  let dst = FixedArray::make(8, b'_')
  assert_eq(br.peek_into(dst, offset=-1, len=4), 0)
  assert_eq(br.peek_into(dst, offset=8, len=4), 0)
  assert_eq(br.peek_into(dst, offset=1, len=0), 0)
  assert_eq(br.peek_into(dst, offset=1, len=4), 4)
  assert_eq(Bytes::from_array(dst), b"_abcd___")

  let dst2 = FixedArray::make(6, b'_')
  assert_eq(br.read_into(dst2, offset=0, len=5), 5)
  assert_eq(Bytes::from_array(dst2), b"abcde_")
  assert_eq(br.to_bytes(), b"f")

  // write_overwrite branches: non-evicting, evicting across wrap, >= max_cap
  assert_eq(br.write_overwrite(b"gh"), 0)
  assert_eq(br.to_bytes(), b"fgh")
  assert_eq(br.write_overwrite(b"ijklm"), 2)
  assert_eq(br.to_bytes(), b"hijklm")
  assert_eq(br.write_overwrite(b"0123456789"), 10)
  assert_eq(br.to_bytes(), b"456789")
  assert_eq(br.read_bytes(4), b"4567")
  assert_eq(br.skip(10), 2)
  assert_true(br.is_empty())

  // Wrapped read_bytes, append_to, drain_into, iter, eq, debug
  ignore(br.write_bytes(b"12345"))
  ignore(br.skip(5))
  ignore(br.write_bytes(b"ABCDEF"))
  let arr : Array[Byte] = [b'>']
  br.append_to(arr)
  assert_eq(Bytes::from_array(arr), b">ABCDEF")
  assert_eq(Bytes::from_array(br.iter().to_array()), b"ABCDEF")
  let unwrapped = @ring.ByteRing::from_bytes(b"ABCDEF", capacity=16)
  let diff_val = @ring.ByteRing::from_bytes(b"ABCXEF")
  let diff_len = @ring.ByteRing::from_bytes(b"ABC")
  assert_eq(br, unwrapped)
  assert_not_eq(br, diff_val)
  assert_not_eq(br, diff_len)
  debug_inspect(
    br,
    content="<ByteRing: <Bytes: [0x41, 0x42, 0x43, 0x44, 0x45, 0x46]>>",
  )

  assert_eq(br.read_bytes(5), b"ABCDE")
  ignore(br.write_bytes(b"12345"))
  let drained : Array[Byte] = []
  br.drain_into(drained)
  assert_eq(Bytes::from_array(drained), b"F12345")
  assert_true(br.is_empty())

  // Explicitly wrapped drain_into (head = 6, len = 5 across phys_cap = 8)
  ignore(br.write_bytes(b"012345"))
  assert_eq(br.skip(6), 6)
  ignore(br.write_bytes(b"VWXYZ"))
  let wrapped_drain : Array[Byte] = []
  br.drain_into(wrapped_drain)
  assert_eq(Bytes::from_array(wrapped_drain), b"VWXYZ")
  assert_true(br.is_empty())

  // Unwrapped append_to & drain_into & read_bytes
  ignore(br.write_bytes(b"hi"))
  let single_out : Array[Byte] = []
  br.append_to(single_out)
  assert_eq(Bytes::from_array(single_out), b"hi")
  let single_drain : Array[Byte] = []
  br.drain_into(single_drain)
  assert_eq(Bytes::from_array(single_drain), b"hi")
  assert_true(br.is_empty())
}

///|
test "byte_ring cross-wrap memscan framing and ascii checks" {
  let br = @ring.ByteRing(16)
  // Unwrapped single segment scan hits and misses
  ignore(br.write_bytes(b"hello,world"))
  assert_eq(br.find_byte(b','), Some(5))
  assert_eq(br.find_byte(b'!'), None)
  assert_eq(br.find_byte2(b';', b','), Some(5))
  assert_eq(br.find_byte2(b';', b'!'), None)
  let sv = @memscan.SearchValues(b",;\n")
  assert_eq(br.find_any(sv), Some(5))
  let sv_miss = @memscan.SearchValues(b"XYZ")
  assert_eq(br.find_any(sv_miss), None)
  assert_eq(br.count_byte(b'l'), 3)
  assert_true(br.is_valid_ascii())
  // Non-ASCII in unwrapped segment
  br.clear()
  ignore(br.write_bytes(b"abc\xffdef"))
  assert_false(br.is_valid_ascii())

  // Wrapped two-segment layout: head = 12 (phys_cap = 16), write 12 bytes
  // First segment: [12..16) = b"line", second segment: [0..8) = b"1\nline2\n"
  br.clear()
  ignore(br.write_bytes(b"0123456789ab"))
  assert_eq(br.skip(12), 12)
  assert_eq(br.write_bytes(b"line1\nline2\n"), 12)
  assert_eq(br.find_byte(b'i'), Some(1)) // first segment hit
  assert_eq(br.find_byte(b'\n'), Some(5)) // second segment hit
  assert_eq(br.find_byte(b'z'), None) // wrapped miss
  assert_eq(br.find_byte2(b'e', b'2'), Some(3)) // first segment hit
  assert_eq(br.find_byte2(b'2', b'9'), Some(10)) // second segment hit
  assert_eq(br.find_byte2(b'x', b'y'), None) // wrapped miss
  let sv_first = @memscan.SearchValues(b"en")
  let sv_second = @memscan.SearchValues(b"12")
  assert_eq(br.find_any(sv_first), Some(2))
  assert_eq(br.find_any(sv_second), Some(4))
  assert_eq(br.find_any(sv_miss), None)
  assert_eq(br.count_byte(b'\n'), 2)
  assert_eq(br.count_byte(b'l'), 2)
  assert_true(br.is_valid_ascii())

  // Frame extraction via read_until (wraps across boundary) and read_until_into
  assert_eq(br.read_until(b'\n'), Some(b"line1\n"))
  let line_buf : Array[Byte] = []
  assert_true(br.read_until_into(b'\n', line_buf))
  assert_eq(Bytes::from_array(line_buf), b"line2\n")
  assert_eq(br.read_until(b'\n'), None)
  assert_false(br.read_until_into(b'\n', line_buf))

  // Wrapped read_until_into where frame itself spans wrap boundary
  br.clear()
  ignore(br.write_bytes(b"0123456789abcd"))
  assert_eq(br.skip(14), 14)
  ignore(br.write_bytes(b"ab\ncd"))
  let wrapped_frame : Array[Byte] = []
  assert_true(br.read_until_into(b'\n', wrapped_frame))
  assert_eq(Bytes::from_array(wrapped_frame), b"ab\n")
  assert_eq(br.to_bytes(), b"cd")

  // Wrapped is_valid_ascii where non-ASCII byte is in second segment only
  br.clear()
  ignore(br.write_bytes(b"0123456789abcd"))
  assert_eq(br.skip(14), 14)
  ignore(br.write_bytes(b"ok\x80!"))
  assert_false(br.is_valid_ascii())
}

///|
test "byte_ring differential fuzz across pow2 and non-pow2 capacities" {
  let caps : Array[Int32] = [1, 3, 4, 5, 8, 13, 16]
  let mut state : UInt32 = 0xCAFE_BABEU
  let alphabet = b"abc\nxyz\n"
  for cap in caps {
    let br = @ring.ByteRing(cap)
    let model : Array[Byte] = []
    for step in 0..<1500 {
      state = state * 1664525U + 1013904223U
      let op = (state >> 24).reinterpret_as_int() % 9
      let b = alphabet[(state & 7U).reinterpret_as_int()]
      match op {
        0 => {
          let ok = br.try_write_byte(b)
          if model.length() < cap {
            assert_true(ok)
            model.push(b)
          } else {
            assert_false(ok)
          }
        }
        1 => {
          let ev = br.write_overwrite_byte(b)
          if model.length() == cap {
            let old = model.remove(0)
            assert_eq(ev, Some(old))
          } else {
            assert_eq(ev, None)
          }
          model.push(b)
        }
        2 => {
          let got = br.read_byte()
          let exp : Byte? = if model.is_empty() {
            None
          } else {
            Some(model.remove(0))
          }
          assert_eq(got, exp)
        }
        3 => {
          let chunk_len = ((state >> 8) & 15U).reinterpret_as_int()
          let chunk_arr : Array[Byte] = []
          for j in 0..<chunk_len {
            chunk_arr.push(alphabet[(step + j) & 7])
          }
          let chunk = Bytes::from_array(chunk_arr)
          let wrote = br.write_bytes(chunk)
          let room = cap - model.length()
          let exp_wrote = if chunk_len <= room { chunk_len } else { room }
          assert_eq(wrote, exp_wrote)
          for j in 0..<exp_wrote {
            model.push(chunk_arr[j])
          }
        }
        4 => {
          let chunk_len = ((state >> 8) & 15U).reinterpret_as_int()
          let chunk_arr : Array[Byte] = []
          for j in 0..<chunk_len {
            chunk_arr.push(alphabet[(step + j) & 7])
          }
          let chunk = Bytes::from_array(chunk_arr)
          let dropped = br.write_overwrite(chunk)
          let total_before = model.length() + chunk_len
          let exp_dropped = if total_before > cap {
            total_before - cap
          } else {
            0
          }
          assert_eq(dropped, exp_dropped)
          for x in chunk_arr {
            model.push(x)
          }
          while model.length() > cap {
            ignore(model.remove(0))
          }
        }
        5 => {
          let k = ((state >> 12) & 7U).reinterpret_as_int()
          let out = FixedArray::make(k + 2, b'\x00')
          let read_n = br.read_into(out, offset=1, len=k)
          let exp_n = if k <= model.length() { k } else { model.length() }
          assert_eq(read_n, exp_n)
          for j in 0..<exp_n {
            assert_eq(out[1 + j], model.remove(0))
          }
        }
        6 => {
          let k = ((state >> 12) & 7U).reinterpret_as_int()
          let skipped = br.skip(k)
          let exp_k = if k <= model.length() { k } else { model.length() }
          assert_eq(skipped, exp_k)
          for _ in 0..<exp_k {
            ignore(model.remove(0))
          }
        }
        7 => {
          let got_frame = br.read_until(b'\n')
          let mut found = -1
          for j in 0..<model.length() {
            if model[j] == b'\n' {
              found = j
              break
            }
          }
          if found < 0 {
            assert_eq(got_frame, None)
          } else {
            let exp_arr : Array[Byte] = []
            for _ in 0..<=found {
              exp_arr.push(model.remove(0))
            }
            assert_eq(got_frame, Some(Bytes::from_array(exp_arr)))
          }
        }
        _ => {
          let k = ((state >> 12) & 7U).reinterpret_as_int()
          let got = br.read_bytes(k)
          let exp_n = if k <= model.length() { k } else { model.length() }
          let exp_arr : Array[Byte] = []
          for _ in 0..<exp_n {
            exp_arr.push(model.remove(0))
          }
          assert_eq(got, Bytes::from_array(exp_arr))
        }
      }
      assert_eq(br.length(), model.length())
      assert_eq(br.is_empty(), model.is_empty())
      assert_eq(br.is_full(), model.length() == cap)
      if step % 20 == 0 {
        assert_eq(br.to_bytes(), Bytes::from_array(model))
      }
    }
    assert_eq(br.to_bytes(), Bytes::from_array(model))
  }
}
