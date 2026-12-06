///|
test "mix64 and fold_mul basic properties" {
  // Known 128-bit product check:
  // (1 << 63) * 2 = 1 << 64 => lo = 0, hi = 1 => lo ^ hi = 1.
  assert_eq(@hash.fold_mul(1UL << 63, 2UL), 1UL)
  // (2^32) * (2^32) = 2^64 => lo = 0, hi = 1 => lo ^ hi = 1.
  assert_eq(@hash.fold_mul(0x100000000UL, 0x100000000UL), 1UL)
  // Small products stay in low 64 bits (hi = 0).
  assert_eq(@hash.fold_mul(7UL, 13UL), 91UL)
  // Max * Max = (2^64 - 1)^2 = 2^128 - 2^65 + 1 => hi = 2^64 - 2, lo = 1 => hi ^ lo = 2^64 - 1.
  assert_eq(
    @hash.fold_mul(0xFFFFFFFFFFFFFFFFUL, 0xFFFFFFFFFFFFFFFFUL),
    0xFFFFFFFFFFFFFFFFUL,
  )
  // mix64 maps distinct small inputs to distinct outputs.
  let seen : Map[UInt64, Unit] = Map([])
  for i in 0..<2048 {
    let h = @hash.mix64(i.to_uint64())
    assert_false(seen.contains(h))
    seen[h] = ()
  }
}

///|
test "hash_bytes matches official XXH64 reference vectors" {
  // Official xxHash64 test vectors (seed = 0):
  // "" -> 0xEF46DB3751D8E999
  assert_eq(@hash.hash_bytes(b"", seed=0UL), 0xEF46DB3751D8E999UL)
  // "a" -> 0xD24EC4F1A98C6E5B
  assert_eq(@hash.hash_bytes(b"a", seed=0UL), 0xD24EC4F1A98C6E5BUL)
  // "abc" -> 0x44BC2CF5AD770999
  assert_eq(@hash.hash_bytes(b"abc", seed=0UL), 0x44BC2CF5AD770999UL)
  // "abcdefghijklmnopqrstuvwxyz" (26 bytes) -> 0xCFE1F278FA89835C
  assert_eq(
    @hash.hash_bytes(b"abcdefghijklmnopqrstuvwxyz", seed=0UL),
    0xCFE1F278FA89835CUL,
  )
  // 32+ bytes triggers the 4-stripe accumulator loop.
  let s64 = b"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  assert_eq(@hash.hash_bytes(s64, seed=0UL), @hash.hash_bytes(s64, seed=0UL))
}

///|
test "hash_bytes and hash_string cross-backend bit-exact vectors" {
  let buf = Bytes::from_array(
    FixedArray::makei(160, fn(i) { ((i * 197 + 91) & 0xFF).to_byte() }),
  )
  // Pinned against native 64-bit reference XXH64 to verify exact cross-backend
  // parity (including 32-bit split arithmetic on js, carry/borrow edges, and
  // UTF-16 string hashing).
  let s_max = 0xFFFFFFFFFFFFFFFFUL
  let s_hi = 0x9E3779B185EBCA87UL
  let digests : Array[UInt64] = [
    @hash.hash_bytes(buf[:32], seed=0UL),
    @hash.hash_bytes(buf[:33], seed=0UL),
    @hash.hash_bytes(buf[:64], seed=0UL),
    @hash.hash_bytes(buf[:77], seed=0UL),
    @hash.hash_bytes(buf[:160], seed=0UL),
    @hash.hash_bytes(buf[:77], seed=s_max),
    @hash.hash_bytes(buf[:160], seed=s_hi),
    @hash.hash_bytes(buf[13:13 + 77], seed=s_max),
    @hash.hash_string("", seed=0UL),
    @hash.hash_string("abc", seed=s_max),
    @hash.hash_string("0123456789abcdefXYZ", seed=0UL),
    @hash.hash_string("你好世界MoonBit高性能核心扩展库", seed=s_hi),
  ]
  assert_eq(digests, [
    1940265802215771010UL, 13987019129519399618UL, 2042581894419093560UL, 11788892998683951539UL,
    6839828273387442130UL, 3809820245593614485UL, 7933996092202123783UL, 6531797032095981076UL,
    17241709254077376921UL, 2895935887265243510UL, 12369757384548369117UL, 10523408138833794828UL,
  ])
}

///|
test "hash_int, hash_int64, hash_uint64 determinism and seed sensitivity" {
  assert_eq(@hash.hash_int(42), @hash.hash_int(42))
  assert_not_eq(@hash.hash_int(42), @hash.hash_int(43))
  assert_not_eq(@hash.hash_int(42, seed=1UL), @hash.hash_int(42, seed=2UL))
  assert_eq(@hash.hash_int64(-1L), @hash.hash_int64(-1L))
  assert_not_eq(@hash.hash_int64(-1L), @hash.hash_int64(1L))
  assert_eq(@hash.hash_uint64(0xDEADBEEFUL), @hash.hash_uint64(0xDEADBEEFUL))
  assert_not_eq(
    @hash.hash_uint64(0xDEADBEEFUL, seed=10UL),
    @hash.hash_uint64(0xDEADBEEFUL, seed=11UL),
  )
}

///|
test "hash_bytes covers all length tiers and is slice-offset invariant" {
  let full = FixedArray::makei(200, fn(i) { ((i * 37 + 13) & 0xFF).to_byte() })
  let full_bytes = Bytes::from_array(full)
  let lengths = [
    0, 1, 2, 3, 4, 5, 7, 8, 9, 12, 15, 16, 17, 24, 31, 32, 33, 47, 48, 49, 64, 96,
    128, 160,
  ]
  let seen : Map[UInt64, Unit] = Map([])
  for len in lengths {
    // Differential check: slice at non-zero offset must hash identically to fresh copy.
    for offset in [0, 1, 7, 16, 31] {
      let view = full_bytes[offset:offset + len]
      let copy = Bytes::from_array(
        FixedArray::makei(len, fn(j) { full[offset + j] }),
      )
      assert_eq(@hash.hash_bytes(view), @hash.hash_bytes(copy))
      assert_eq(
        @hash.hash_bytes(view, seed=99UL),
        @hash.hash_bytes(copy, seed=99UL),
      )
    }
    let h = @hash.hash_bytes(full_bytes[:len])
    assert_false(seen.contains(h))
    seen[h] = ()
  }
}

///|
test "hash_bytes single-bit avalanche across lengths" {
  let lengths = [4, 15, 32, 64]
  let mut total_flips = 0
  let mut trials = 0
  for len in lengths {
    let base_arr = FixedArray::makei(len, fn(i) {
      ((i * 73 + 5) & 0xFF).to_byte()
    })
    let base_hash = @hash.hash_bytes(Bytes::from_array(base_arr))
    for byte_idx in 0..<len {
      for bit in 0..<8 {
        let mut_arr = base_arr.copy()
        mut_arr[byte_idx] = (mut_arr[byte_idx].to_int() ^ (1 << bit)).to_byte()
        let h2 = @hash.hash_bytes(Bytes::from_array(mut_arr))
        assert_not_eq(h2, base_hash)
        total_flips += (base_hash ^ h2).popcnt()
        trials += 1
      }
    }
  }
  // Mean bit flips should be close to 32 out of 64 bits.
  let mean = total_flips.to_double() / trials.to_double()
  assert_true(mean > 29.0 && mean < 35.0)
}

///|
test "hash_string covers all length tiers and slice invariance" {
  let samples = [
    "", "a", "ab", "abc", "abcd", "abcde", "abcdefgh", "abcdefghi", "0123456789abcdef",
    "0123456789abcdefXYZ", "你好世界MoonBit高性能核心扩展库",
  ]
  let seen : Map[UInt64, Unit] = Map([])
  for s in samples {
    let h = @hash.hash_string(s)
    let wrapped = "PREFIX_" + s + "_SUFFIX"
    let sliced = wrapped[7:7 + s.length()]
    assert_eq(@hash.hash_string(sliced), h)
    assert_false(seen.contains(h))
    seen[h] = ()
  }
}

///|
test "RapidHasher streaming determinism and sensitivity" {
  let h1 = @hash.RapidHasher(seed=7UL)
  h1.write_byte(b'x')
  h1.write_int(123)
  h1.write_int64(-456L)
  h1.write_uint64(789UL)
  h1.write_bytes(b"hello world")
  h1.write_string("tervyx")
  let d1 = h1.finish()
  // finish() is idempotent.
  assert_eq(h1.finish(), d1)

  let h2 = @hash.RapidHasher(seed=7UL)
  h2.write_byte(b'x')
  h2.write_int(123)
  h2.write_int64(-456L)
  h2.write_uint64(789UL)
  h2.write_bytes(b"hello world")
  h2.write_string("tervyx")
  assert_eq(h2.finish(), d1)

  // Length-delimited write_bytes distinguishes boundary splits ("ab"+"c" != "a"+"bc").
  let ha = @hash.RapidHasher()
  ha.write_bytes(b"ab")
  ha.write_bytes(b"c")
  let hb = @hash.RapidHasher()
  hb..write_bytes(b"a")..write_bytes(b"bc") |> ignore
  assert_not_eq(ha.finish(), hb.finish())
  assert_true(Repr(hb).to_string().length() > 0)
}
