///|
test "ring_common verified arithmetic helpers" {
  assert_eq(clamp_ring_cap(-5), 0)
  assert_eq(clamp_ring_cap(0), 0)
  assert_eq(clamp_ring_cap(17), 17)
  assert_eq(clamp_ring_cap(RING_MAX_CAP), RING_MAX_CAP)
  assert_eq(clamp_ring_cap(RING_MAX_CAP + 1), RING_MAX_CAP)

  assert_eq(ring_phys_cap(0), 0)
  assert_eq(ring_phys_cap(1), 1)
  assert_eq(ring_phys_cap(2), 2)
  assert_eq(ring_phys_cap(3), 4)
  assert_eq(ring_phys_cap(4), 4)
  assert_eq(ring_phys_cap(5), 8)
  assert_eq(ring_phys_cap(9), 16)
  assert_eq(ring_phys_cap(RING_MAX_CAP), RING_MAX_CAP)
  assert_eq(ring_phys_cap(RING_MAX_CAP + 1), RING_MAX_CAP)

  assert_eq(ring_first_len(0, 0, 0), 0)
  assert_eq(ring_first_len(2, 0, 4), 0)
  assert_eq(ring_first_len(1, 2, 4), 2)
  assert_eq(ring_first_len(3, 3, 4), 1)

  assert_eq(clamp_range_len(8, -1, 4), 0)
  assert_eq(clamp_range_len(8, 8, 4), 0)
  assert_eq(clamp_range_len(8, 2, 0), 0)
  assert_eq(clamp_range_len(8, 2, 3), 3)
  assert_eq(clamp_range_len(8, 6, 5), 2)

  assert_eq(ring_overwrite_drop(2, 5, 2), 0)
  assert_eq(ring_overwrite_drop(3, 5, 4), 2)
  assert_eq(ring_overwrite_drop(3, 5, 5), 3)
  assert_eq(ring_overwrite_drop(3, 5, 8), 6)
  assert_eq(ring_overwrite_drop(0, 0, 4), 4)
}

///|
test "byte_ring int32 wrap-around across INT32_MAX boundary" {
  let br = ByteRing(5)
  assert_eq(br.buf.length(), 8)
  assert_eq(br.mask, 7)
  br.head = 0x7FFF_FFFE
  br.tail = 0x7FFF_FFFE

  assert_eq(br.write_bytes(b"ab\ncd"), 5)
  assert_true(br.is_full())
  assert_eq(br.length(), 5)
  assert_eq(br.to_bytes(), b"ab\ncd")
  assert_eq(br.find_byte(b'\n'), Some(2))
  assert_eq(br.read_until(b'\n'), Some(b"ab\n"))
  assert_eq(br.to_bytes(), b"cd")
  assert_eq(br.write_overwrite(b"1234"), 1)
  assert_eq(br.to_bytes(), b"d1234")
  let out = FixedArray::make(5, b'\x00')
  assert_eq(br.read_into(out), 5)
  assert_eq(Bytes::from_array(out), b"d1234")
  assert_true(br.is_empty())
}

///|
test "ring_buf int32 wrap-around across INT32_MAX boundary" {
  let rb : RingBuf[Int32] = RingBuf(3)
  assert_eq(rb.buf.length(), 4)
  assert_eq(rb.mask, 3)
  // Place monotonic head/tail right before Int32::max_value (0x7FFF_FFFF).
  rb.head = 0x7FFF_FFFE
  rb.tail = 0x7FFF_FFFE

  assert_true(rb.is_empty())
  assert_true(rb.try_push_back(10))
  assert_true(rb.try_push_back(20))
  // Now tail wraps into negative Int32 space (-0x8000_0000).
  assert_true(rb.try_push_back(30))
  assert_true(rb.is_full())
  assert_eq(rb.length(), 3)
  assert_eq(rb.front(), Some(10))
  assert_eq(rb.back(), Some(30))
  assert_eq(rb.get(0), Some(10))
  assert_eq(rb.get(1), Some(20))
  assert_eq(rb.get(2), Some(30))
  assert_eq(rb.to_array(), [10, 20, 30])

  // Overwrite across the signed overflow boundary
  assert_eq(rb.push_overwrite(40), Some(10))
  assert_eq(rb.push_overwrite(50), Some(20))
  assert_eq(rb.to_array(), [30, 40, 50])
  assert_eq(rb.push_overwrite_front(25), Some(50))
  assert_eq(rb.to_array(), [25, 30, 40])

  // Verify as_views, each, iter, retain, extract_if, append_to, drain_into
  let (v1, v2) = rb.as_views()
  let combined : Array[Int32] = []
  combined.append(v1)
  combined.append(v2)
  assert_eq(combined, [25, 30, 40])

  let seen : Array[Int32] = []
  rb.each(fn(x) { seen.push(x) })
  assert_eq(seen, [25, 30, 40])
  assert_eq(rb.iter().to_array(), [25, 30, 40])

  let ext : Array[Int32] = []
  rb.extract_if(fn(x) { x == 30 }, ext)
  assert_eq(ext, [30])
  assert_eq(rb.to_array(), [25, 40])

  // Also test wrap-around across 0x7FFF_FFFF via retain and drain_into
  rb.head = 0x7FFF_FFFF
  rb.tail = 0x7FFF_FFFF
  assert_true(rb.try_push_back(1))
  assert_true(rb.try_push_back(2))
  assert_true(rb.try_push_back(3))
  rb.retain(fn(x) { x != 2 })
  assert_eq(rb.to_array(), [1, 3])
  let out : Array[Int32] = []
  rb.drain_into(out)
  assert_eq(out, [1, 3])
  assert_true(rb.is_empty())
}
