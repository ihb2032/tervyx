///|
test "bfuse8_and_16_empty_tiny_and_duplicates" {
  // Empty filters
  let e8 = @filter.BinaryFuse8::from_hashes([]).unwrap()
  assert_eq(e8.length(), 0)
  assert_true(e8.is_empty())
  assert_eq(e8.byte_size(), 0)
  assert_eq(e8.bits_per_key(), 0.0)
  assert_eq(e8.contains_hash(1UL), false)
  assert_eq(e8.contains(0), false)
  assert_eq(e8.contains(b"x"[:]), false)
  assert_eq(e8.contains("x"[:]), false)
  assert_eq(e8.contains(1L), false)
  assert_eq(e8.contains(1UL), false)
  assert_eq(e8.contains(42), false)
  assert_eq(@filter.BinaryFuse8::from_bytes(e8.to_bytes()), Some(e8))

  let e16 = @filter.BinaryFuse16::from_hashes([]).unwrap()
  assert_eq(e16.length(), 0)
  assert_true(e16.is_empty())
  assert_eq(e16.byte_size(), 0)
  assert_eq(e16.bits_per_key(), 0.0)
  assert_eq(e16.contains_hash(1UL), false)
  assert_eq(e16.contains(0), false)
  assert_eq(e16.contains(b"x"[:]), false)
  assert_eq(e16.contains("x"[:]), false)
  assert_eq(e16.contains(1L), false)
  assert_eq(e16.contains(1UL), false)
  assert_eq(e16.contains(42), false)
  assert_eq(@filter.BinaryFuse16::from_bytes(e16.to_bytes()), Some(e16))

  // Tiny sets (n = 1, 2, 3, 10)
  for n in [1, 2, 3, 10] {
    let ks : Array[Int32] = []
    for i in 0..<n {
      ks.push(i * 13 - 5)
    }
    let f8 = @filter.BinaryFuse8::from_keys(ks).unwrap()
    let f16 = @filter.BinaryFuse16::from_keys(ks).unwrap()
    assert_eq(f8.length(), n)
    assert_eq(f16.length(), n)
    assert_eq(f8.is_empty(), false)
    assert_eq(f16.is_empty(), false)
    assert_true(f8.bits_per_key() > 0.0)
    assert_true(f16.bits_per_key() > 0.0)
    for k in ks {
      assert_true(f8.contains(k))
      assert_true(f16.contains(k))
    }
    assert_eq(@filter.BinaryFuse8::from_bytes(f8.to_bytes()), Some(f8))
    assert_eq(@filter.BinaryFuse16::from_bytes(f16.to_bytes()), Some(f16))
  }

  // Heavy duplicate keys are deduplicated automatically
  let dup_hashes : Array[UInt64] = [
    100UL, 200UL, 100UL, 300UL, 200UL, 200UL, 400UL, 100UL,
  ]
  let d8 = @filter.BinaryFuse8::from_hashes(dup_hashes).unwrap()
  let d16 = @filter.BinaryFuse16::from_hashes(dup_hashes).unwrap()
  assert_eq(d8.length(), 4)
  assert_eq(d16.length(), 4)
  for h in [100UL, 200UL, 300UL, 400UL] {
    assert_true(d8.contains_hash(h))
    assert_true(d16.contains_hash(h))
  }

  // All-identical keys collapse to 1 unique key
  let one_dup8 = @filter.BinaryFuse8::from_hashes([9UL, 9UL, 9UL]).unwrap()
  assert_eq(one_dup8.length(), 1)
  assert_true(one_dup8.contains_hash(9UL))
}

///|
test "bfuse8_and_16_typed_constructors_and_queries" {
  let bkeys : Array[BytesView] = [b"alpha", b"beta", b"gamma", b"delta"]
  let fb8 = @filter.BinaryFuse8::from_keys(bkeys).unwrap()
  let fb16 = @filter.BinaryFuse16::from_keys(bkeys).unwrap()
  for k in bkeys {
    assert_true(fb8.contains(k))
    assert_true(fb16.contains(k))
  }
  let owned_bytes : Array[Bytes] = [b"alpha", b"beta", b"gamma", b"delta"]
  let fob8 = @filter.BinaryFuse8::from_keys(owned_bytes).unwrap()
  let fob16 = @filter.BinaryFuse16::from_keys(owned_bytes).unwrap()
  for k in owned_bytes {
    assert_true(fob8.contains(k))
    assert_true(fob16.contains(k))
  }

  let skeys : Array[StringView] = ["one", "two", "three", "four", "five"]
  let fs8 = @filter.BinaryFuse8::from_keys(skeys).unwrap()
  let fs16 = @filter.BinaryFuse16::from_keys(skeys).unwrap()
  for k in skeys {
    assert_true(fs8.contains(k))
    assert_true(fs16.contains(k))
  }

  // Int64, UInt64, and Int32 FilterKey queries
  let i64s : Array[Int64] = [-100L, 0L, 1234567890123L]
  let fi64_8 = @filter.BinaryFuse8::from_keys(i64s).unwrap()
  let fi64_16 = @filter.BinaryFuse16::from_keys(i64s).unwrap()
  for v in i64s {
    assert_true(fi64_8.contains(v))
    assert_true(fi64_16.contains(v))
  }

  let u64s : Array[UInt64] = [0UL, 42UL, 0xFFFF_FFFF_FFFF_FFFFUL]
  let fu64_8 = @filter.BinaryFuse8::from_keys(u64s).unwrap()
  let fu64_16 = @filter.BinaryFuse16::from_keys(u64s).unwrap()
  for v in u64s {
    assert_true(fu64_8.contains(v))
    assert_true(fu64_16.contains(v))
  }

  let gkeys : Array[Int32] = [10, 20, 30, 40]
  let fg8 = @filter.BinaryFuse8::from_keys(gkeys).unwrap()
  let fg16 = @filter.BinaryFuse16::from_keys(gkeys).unwrap()
  for v in gkeys {
    assert_true(fg8.contains(v))
    assert_true(fg16.contains(v))
  }
}

///|
test "bfuse_cross_backend_js_zero_bigint_parity" {
  // Verifies `Int32` `FilterKey` `contains` matches `contains_hash(@hash.hash_int(x))`
  // on hits AND misses across edge signed/unsigned 32-bit values (including JS
  // zero-BigInt 32-bit fastrange + double mix64).
  let samples : Array[Int32] = [
    0, 1, -1, 2, -2, 42, -42, 123456789, -987654321, 0x7FFF_FFFF, -0x8000_0000, 0x1234_5678,
    -0x1234_5678,
  ]
  for i in 0..<200 {
    samples.push(i * 97 - 500)
  }
  let f8 = @filter.BinaryFuse8::from_keys(samples).unwrap()
  let f16 = @filter.BinaryFuse16::from_keys(samples).unwrap()
  for x in samples {
    assert_true(f8.contains(x))
    assert_true(f8.contains_hash(@hash.hash_int(x)))
    assert_true(f16.contains(x))
    assert_true(f16.contains_hash(@hash.hash_int(x)))
  }
  for i in 10000..<10500 {
    assert_eq(f8.contains(i), f8.contains_hash(@hash.hash_int(i)))
    assert_eq(f16.contains(i), f16.contains_hash(@hash.hash_int(i)))
  }
}

///|
test "bfuse_zero_false_negatives_compactness_and_fpr" {
  let n = 10000
  let ks : Array[Int32] = Array(capacity=n)
  for i in 0..<n {
    ks.push(i)
  }
  let f8 = @filter.BinaryFuse8::from_keys(ks).unwrap()
  let f16 = @filter.BinaryFuse16::from_keys(ks).unwrap()
  assert_eq(f8.length(), n)
  assert_eq(f16.length(), n)
  // Compactness: ~10.2 bits/key for n=10k on BinaryFuse8, ~20.5 on BinaryFuse16
  assert_true(f8.bits_per_key() < 11.0)
  assert_true(f16.bits_per_key() < 22.0)

  // Zero false negatives across all 10,000 source keys
  for i in 0..<n {
    assert_true(f8.contains(i))
    assert_true(f16.contains(i))
  }

  // Empirical FPR over 20,000 disjoint keys
  let mut fp8 = 0
  let mut fp16 = 0
  for i in n..<(n + 20000) {
    if f8.contains(i) {
      fp8 += 1
    }
    if f16.contains(i) {
      fp16 += 1
    }
  }
  // Expected: ~78/20000 (0.39%) for BinaryFuse8, ~0.3/20000 (0.0015%) for BinaryFuse16
  assert_true(fp8 < 180)
  assert_true(fp16 < 10)
}

///|
test "bfuse_serialization_validation_eq_and_debug" {
  let f8 = @filter.BinaryFuse8::from_keys([1, 2, 3, 4, 5]).unwrap()
  let f16 = @filter.BinaryFuse16::from_keys([1, 2, 3, 4, 5]).unwrap()
  let raw8 = f8.to_bytes()
  let raw16 = f16.to_bytes()
  assert_eq(@filter.BinaryFuse8::from_bytes(raw8), Some(f8))
  assert_eq(@filter.BinaryFuse16::from_bytes(raw16), Some(f16))

  // Cross-magic & malformed buffers rejected
  assert_eq(@filter.BinaryFuse8::from_bytes(b"short"), None)
  assert_eq(@filter.BinaryFuse16::from_bytes(b"short"), None)
  assert_eq(@filter.BinaryFuse8::from_bytes(raw16), None)
  assert_eq(@filter.BinaryFuse16::from_bytes(raw8), None)

  // Truncated payload
  assert_eq(@filter.BinaryFuse8::from_bytes(raw8[:raw8.length() - 1]), None)
  assert_eq(@filter.BinaryFuse16::from_bytes(raw16[:raw16.length() - 1]), None)

  // Corrupted header fields for both 8-bit and 16-bit
  let empty8_raw = @filter.BinaryFuse8::from_hashes([]).unwrap().to_bytes()
  let empty8_extra = FixedArray::make(25, b'\x00')
  for i in 0..<24 {
    empty8_extra[i] = empty8_raw[i]
  }
  assert_eq(
    @filter.BinaryFuse8::from_bytes(Bytes::from_array(empty8_extra)),
    None,
  )

  let empty16_raw = @filter.BinaryFuse16::from_hashes([]).unwrap().to_bytes()
  let empty16_extra = FixedArray::make(25, b'\x00')
  for i in 0..<24 {
    empty16_extra[i] = empty16_raw[i]
  }
  assert_eq(
    @filter.BinaryFuse16::from_bytes(Bytes::from_array(empty16_extra)),
    None,
  )

  // Negative size, invalid seg_len (non-pow2 / too small), invalid seg_count (0)
  fn patch_header(src : Bytes, off : Int32, v : Int32) -> Bytes {
    let arr = FixedArray::make(src.length(), b'\x00')
    for i in 0..<src.length() {
      arr[i] = src[i]
    }
    arr[off] = (v & 0xFF).to_byte()
    arr[off + 1] = ((v >> 8) & 0xFF).to_byte()
    arr[off + 2] = ((v >> 16) & 0xFF).to_byte()
    arr[off + 3] = ((v >> 24) & 0xFF).to_byte()
    Bytes::from_array(arr)
  }

  assert_eq(@filter.BinaryFuse8::from_bytes(patch_header(raw8, 4, -1)), None)
  assert_eq(@filter.BinaryFuse8::from_bytes(patch_header(raw8, 16, 5)), None)
  assert_eq(@filter.BinaryFuse8::from_bytes(patch_header(raw8, 20, 0)), None)

  assert_eq(@filter.BinaryFuse16::from_bytes(patch_header(raw16, 4, -1)), None)
  assert_eq(@filter.BinaryFuse16::from_bytes(patch_header(raw16, 16, 2)), None)
  assert_eq(@filter.BinaryFuse16::from_bytes(patch_header(raw16, 20, 0)), None)

  // Eq (header mismatch, fingerprint mismatch) & Debug
  let other8 = @filter.BinaryFuse8::from_keys([1, 2, 3]).unwrap()
  assert_true(f8 != other8)
  let flip8 = patch_header(raw8, 24, raw8[24].to_int() ^ 1)
  let f8_mut = @filter.BinaryFuse8::from_bytes(flip8).unwrap()
  assert_true(f8 != f8_mut)

  let other16 = @filter.BinaryFuse16::from_keys([1, 2, 3]).unwrap()
  assert_true(f16 != other16)
  let flip16 = patch_header(raw16, 24, raw16[24].to_int() ^ 1)
  let f16_mut = @filter.BinaryFuse16::from_bytes(flip16).unwrap()
  assert_true(f16 != f16_mut)

  debug_inspect(f8, content="<BinaryFuse8: (5, 24)>")
  debug_inspect(f16, content="<BinaryFuse16: (5, 48)>")

  // Verify canonical empty header validation rejects non-canonical empty headers.
  let empty_ints : Array[Int32] = []
  let empty8 = @filter.BinaryFuse8::from_keys(empty_ints).unwrap().to_bytes()
  assert_eq(@filter.BinaryFuse8::from_bytes(patch_header(empty8, 8, 99)), None)
  let empty16 = @filter.BinaryFuse16::from_keys(empty_ints).unwrap().to_bytes()
  assert_eq(
    @filter.BinaryFuse16::from_bytes(patch_header(empty16, 16, 4)),
    None,
  )
}

///|
priv struct CustomFilterKey {
  tag : String
  id : Int32
}

///|
impl @filter.FilterKey for CustomFilterKey with fn filter_hash(self) {
  let h = @hash.RapidHasher()
  h..write_string(self.tag)..write_int(self.id).finish()
}

///|
test "BinaryFuse8 and BinaryFuse16 unified FilterKey impls" {
  let keys : Array[String] = ["alpha", "beta", "gamma", "delta", "epsilon"]
  let f8_keys = @filter.BinaryFuse8::from_keys(keys).unwrap()
  let f16_keys = @filter.BinaryFuse16::from_keys(keys).unwrap()
  for k in keys {
    assert_true(f8_keys.contains(k))
    assert_true(f16_keys.contains(k))
  }

  let custom : Array[CustomFilterKey] = [
    { tag: "u", id: 1, },
    { tag: "u", id: 2, },
    { tag: "v", id: 3, },
  ]
  let f8_custom = @filter.BinaryFuse8::from_keys(custom).unwrap()
  let f16_custom = @filter.BinaryFuse16::from_keys(custom).unwrap()
  for k in custom {
    assert_true(f8_custom.contains(k))
    assert_true(f16_custom.contains(k))
  }
}
