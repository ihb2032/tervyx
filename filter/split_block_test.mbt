///|
test "sbbf_constructors_metadata_and_types" {
  let bf = @filter.SplitBlockBloom(expected_items=100, fp_rate=0.01)
  assert_true(bf.num_blocks() >= 1)
  assert_eq(bf.byte_size(), bf.num_blocks() * 32)
  assert_eq(bf.bit_size(), bf.num_blocks().to_int64() * 256L)
  assert_true(bf.is_empty())
  assert_eq(bf.fill_ratio(), 0.0)

  // Typed insertion & membership across all input types
  bf.insert_hash(0x1234_5678_9ABC_DEF0UL)
  bf.insert_bytes(b"parquet-sbbf")
  bf.insert_string("tervyx-filter")
  bf.insert_int(42)
  bf.insert_int(-1)
  bf.insert_int64(0x1122_3344_5566_7788L)
  bf.insert_uint64(0xFEDC_BA98_7654_3210UL)
  bf.insert(("generic", 7))

  assert_eq(bf.is_empty(), false)
  assert_true(bf.fill_ratio() > 0.0 && bf.fill_ratio() < 1.0)
  assert_true(bf.contains_hash(0x1234_5678_9ABC_DEF0UL))
  assert_true(bf.contains_bytes(b"parquet-sbbf"))
  assert_true(bf.contains_string("tervyx-filter"))
  assert_true(bf.contains_int(42))
  assert_true(bf.contains_int(-1))
  assert_true(bf.contains_int64(0x1122_3344_5566_7788L))
  assert_true(bf.contains_uint64(0xFEDC_BA98_7654_3210UL))
  assert_true(bf.contains(("generic", 7)))

  // Edge constructors: expected_items <= 0, extreme fp_rate, NaN, from_blocks
  let tiny = @filter.SplitBlockBloom(expected_items=0)
  assert_eq(tiny.num_blocks(), 1)
  assert_eq(tiny.byte_size(), 32)
  let neg = @filter.SplitBlockBloom(expected_items=-50)
  assert_eq(neg.num_blocks(), 1)
  let nan_fp = @filter.SplitBlockBloom(expected_items=10, fp_rate=0.0 / 0.0)
  assert_true(nan_fp.num_blocks() >= 1)
  let hi_fp = @filter.SplitBlockBloom(expected_items=100, fp_rate=0.9)
  assert_true(hi_fp.num_blocks() >= 1)
  let b3 = @filter.SplitBlockBloom::from_blocks(3)
  assert_eq(b3.num_blocks(), 4)
  assert_eq(b3.byte_size(), 128)
  let b0 = @filter.SplitBlockBloom::from_blocks(0)
  assert_eq(b0.num_blocks(), 1)
}

///|
test "sbbf_bit_exact_hash_int_cross_backend_parity" {
  // Verifies `insert_int` / `contains_int` (including JS zero-BigInt 32-bit
  // mix64 path) match `insert_hash(@hash.hash_int(x))` bit-for-bit.
  let a = @filter.SplitBlockBloom::from_blocks(16)
  let b = @filter.SplitBlockBloom::from_blocks(16)
  let samples : Array[Int32] = [
    0, 1, -1, 2, -2, 42, -42, 123456789, -987654321, 0x7FFF_FFFF, -0x8000_0000, 0x1234_5678,
    -0x1234_5678,
  ]
  for x in samples {
    a.insert_int(x)
    b.insert_hash(@hash.hash_int(x))
  }
  assert_eq(a, b)
  assert_eq(a.to_bytes(), b.to_bytes())
  for x in samples {
    assert_true(a.contains_int(x))
    assert_true(b.contains_int(x))
    assert_true(a.contains_hash(@hash.hash_int(x)))
  }
  // Check generic `insert` / `contains` parity too
  let ga = @filter.SplitBlockBloom::from_blocks(8)
  let gb = @filter.SplitBlockBloom::from_blocks(8)
  for x in samples {
    ga.insert(x)
    gb.insert_hash(@hash.hash_int(x.hash()))
  }
  assert_eq(ga, gb)
  for x in samples {
    assert_true(ga.contains(x))
  }
}

///|
test "sbbf_parquet_serialization_and_validation" {
  // Single-block and multi-block serialization round-trip
  let bf = @filter.SplitBlockBloom::from_blocks(4)
  for i in 0..<25 {
    bf.insert_int(i * 17)
  }
  let raw = bf.to_bytes()
  assert_eq(raw.length(), 128)
  assert_eq(@filter.SplitBlockBloom::from_bytes(raw), Some(bf))

  // Verify exact Parquet bit placement for a single known 64-bit hash:
  // h_hi = 0x8000_0000 => with 4 blocks (shift=30, mask=3), block_idx = 2.
  let single = @filter.SplitBlockBloom::from_blocks(4)
  let h : UInt64 = (0x8000_0000UL << 32) | 0x0000_0001UL
  single.insert_hash(h)
  let bytes = single.to_bytes()
  // Blocks 0, 1, 3 must remain all-zero; block 2 (bytes 64..<96) has 8 bits set.
  for i in 0..<64 {
    assert_eq(bytes[i], b'\x00')
  }
  for i in 96..<128 {
    assert_eq(bytes[i], b'\x00')
  }
  let mut set_bits = 0
  for i in 64..<96 {
    set_bits += bytes[i].to_int().popcnt()
  }
  assert_eq(set_bits, 8)
  assert_true(single.contains_hash(h))

  // Invalid byte buffers rejected cleanly
  assert_eq(@filter.SplitBlockBloom::from_bytes(b""), None)
  assert_eq(@filter.SplitBlockBloom::from_bytes(Bytes::make(16, b'\x00')), None)
  assert_eq(@filter.SplitBlockBloom::from_bytes(Bytes::make(48, b'\x00')), None)
  // 96 bytes = 3 blocks (not a power of two)
  assert_eq(@filter.SplitBlockBloom::from_bytes(Bytes::make(96, b'\x00')), None)
}

///|
test "sbbf_union_intersect_copy_clear_eq_debug" {
  let a = @filter.SplitBlockBloom::from_blocks(8)
  let b = @filter.SplitBlockBloom::from_blocks(8)
  for i in 0..<40 {
    a.insert_int(i)
  }
  for i in 20..<60 {
    b.insert_int(i)
  }
  let u = a.copy()
  assert_eq(u, a)
  assert_true(u != b)
  assert_true(u.union_with(b))
  for i in 0..<60 {
    assert_true(u.contains_int(i))
  }

  let inter = a.copy()
  assert_true(inter.intersect_with(b))
  for i in 20..<40 {
    assert_true(inter.contains_int(i))
  }

  // Size mismatch returns false without mutating receiver
  let diff = @filter.SplitBlockBloom::from_blocks(16)
  assert_true(a != diff)
  let before = a.copy()
  assert_eq(a.union_with(diff), false)
  assert_eq(a.intersect_with(diff), false)
  assert_eq(a, before)

  a.clear()
  assert_true(a.is_empty())
  assert_eq(a.contains_int(0), false)

  debug_inspect(
    @filter.SplitBlockBloom::from_blocks(2),
    content="<SplitBlockBloom: (2, 64)>",
  )
}

///|
test "sbbf_zero_false_negatives_and_empirical_fpr" {
  let n = 10000
  let bf = @filter.SplitBlockBloom(expected_items=n, fp_rate=0.01)
  for i in 0..<n {
    bf.insert_int(i)
  }
  // Zero false negatives across all 10,000 inserted keys
  for i in 0..<n {
    assert_true(bf.contains_int(i))
  }
  // Empirical false-positive rate on 10,000 disjoint keys should be well under 2%
  let mut fps = 0
  for i in n..<(n * 2) {
    if bf.contains_int(i) {
      fps += 1
    }
  }
  assert_true(fps < 150)
}
