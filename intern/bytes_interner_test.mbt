///|
test "bytes_interner_empty_default_and_slice_views" {
  let empty : @intern.BytesInterner = Default::default()
  assert_true(empty.is_empty())
  assert_eq(empty.length(), 0)
  assert_eq(empty.capacity(), 0)
  assert_eq(empty.get(b"missing"), None)
  assert_eq(empty.contains(b"missing"), false)
  assert_eq(empty.resolve(@intern.Symbol::null()), None)
  assert_eq(empty.contains_symbol(@intern.Symbol::null()), false)
  empty.clear()
  empty.reserve(0)
  empty.reserve(-5)
  let dst : Array[(@intern.Symbol, Bytes)] = []
  empty.append_to(dst)
  assert_eq(dst, [])
  assert_eq(empty.to_array(), [])

  let neg = @intern.BytesInterner([], capacity=-8)
  assert_eq(neg.capacity(), 0)

  // Intern slices of length 0, 1, 2, 3, 4, 5, 7, 8 + binary NUL/high bytes
  let pool = @intern.BytesInterner([])
  let frame = b"XXa|ab|abc|abcd|abcde|abcdefg|\x00\xFF\x80\x7F\x01\x02\x03\x04YY"
  let s0 = pool.intern(b"")
  let s1 = pool.intern(frame[2:3])
  let s2 = pool.intern(frame[4:6])
  let s3 = pool.intern(frame[7:10])
  let s4 = pool.intern(frame[11:15])
  let s5 = pool.intern(frame[16:21])
  let s7 = pool.intern(frame[22:29])
  let s8 = pool.intern(frame[30:38])

  assert_eq(pool.length(), 8)
  assert_eq(pool.intern(b""), s0)
  assert_eq(pool.intern(b"a"), s1)
  assert_eq(pool.intern(b"ab"), s2)
  assert_eq(pool.intern(b"abc"), s3)
  assert_eq(pool.intern(b"abcd"), s4)
  assert_eq(pool.intern(b"abcde"), s5)
  assert_eq(pool.intern(b"abcdefg"), s7)
  assert_eq(pool.intern(b"\x00\xFF\x80\x7F\x01\x02\x03\x04"), s8)

  assert_eq(pool.get(b"abcde"), Some(s5))
  assert_eq(pool.get(b"nope"), None)
  assert_true(pool.contains(b"\x00\xFF\x80\x7F\x01\x02\x03\x04"))
  assert_eq(pool.contains(b"nope"), false)
  assert_eq(pool.resolve(s8), Some(b"\x00\xFF\x80\x7F\x01\x02\x03\x04"))
  assert_true(pool.contains_symbol(s8))

  assert_eq(empty.resolve(s8), None)
  assert_eq(empty.contains_symbol(s8), false)
}

///|
test "bytes_interner_intern_bytes_growth_reserve_and_clear" {
  let pool = @intern.BytesInterner([])
  let syms : Array[@intern.Symbol] = []
  for i in 0..<60 {
    let bs = Bytes::from_array([
      b'k',
      (i & 0xFF).to_byte(),
      ((i * 7) & 0xFF).to_byte(),
      ((i * 13) & 0xFF).to_byte(),
      ((i * 29) & 0xFF).to_byte(),
    ])
    let sym = pool.intern_bytes(bs)
    assert_eq(sym.index(), i)
    syms.push(sym)
  }
  assert_eq(pool.length(), 60)
  for i in 0..<60 {
    let bs = Bytes::from_array([
      b'k',
      (i & 0xFF).to_byte(),
      ((i * 7) & 0xFF).to_byte(),
      ((i * 13) & 0xFF).to_byte(),
      ((i * 29) & 0xFF).to_byte(),
    ])
    assert_eq(pool.intern_bytes(bs), syms[i])
    assert_eq(pool.intern(bs), syms[i])
    assert_eq(pool.resolve(syms[i]), Some(bs))
  }

  let cap_before = pool.capacity()
  pool.reserve(1)
  assert_eq(pool.capacity(), cap_before)
  pool.reserve(500)
  assert_true(pool.capacity() >= 560)

  let cap_after = pool.capacity()
  pool.clear()
  assert_true(pool.is_empty())
  assert_eq(pool.capacity(), cap_after)
  let fresh = pool.intern(b"fresh")
  assert_eq(fresh.index(), 0)
  assert_eq(pool.resolve(fresh), Some(b"fresh"))
}

///|
test "bytes_interner_constructors_iteration_eq_and_debug" {
  let a = @intern.BytesInterner::from_array(
    [b"one", b"two", b"one", b"three"],
    capacity=10,
  )
  let b = @intern.BytesInterner::from_array([b"one", b"two", b"three"])
  let views : Array[BytesView] = [b"one", b"two", b"three"]
  let c = @intern.BytesInterner::from_iter(views.iter())
  assert_eq(a, b)
  assert_eq(b, c)
  assert_eq(a.length(), 3)

  let diff_len = @intern.BytesInterner::from_array([b"one", b"two"])
  let diff_val = @intern.BytesInterner::from_array([b"one", b"TWO", b"three"])
  assert_true(a != diff_len)
  assert_true(a != diff_val)

  let via_each : Array[(@intern.Symbol, Bytes)] = []
  a.each((sym, bs) => via_each.push((sym, bs)))
  let via_iter = a.iter().collect()
  let via_iter2 : Array[(@intern.Symbol, Bytes)] = []
  for sym, bs in a.iter2() {
    via_iter2.push((sym, bs))
  }
  let via_syms = a.symbols().collect()
  let via_bytes = a.bytes().collect()
  let via_arr = a.to_array()

  assert_eq(via_each, via_iter)
  assert_eq(via_iter, via_iter2)
  assert_eq(via_iter, via_arr)
  assert_eq(via_syms.length(), 3)
  assert_eq(via_bytes, [b"one", b"two", b"three"])

  let dst : Array[(@intern.Symbol, Bytes)] = []
  a.append_to(dst)
  assert_eq(dst, via_arr)

  debug_inspect(
    @intern.BytesInterner::from_array([b"a", b"b"]),
    content="<BytesInterner: [<Bytes: [0x61]>, <Bytes: [0x62]>]>",
  )
}

///|
test "bytes_interner_stress_2000_model" {
  let pool = @intern.BytesInterner([])
  let ref_map : Map[Bytes, @intern.Symbol] = Map([])
  let ref_arr : Array[Bytes] = []
  for i in 0..<2000 {
    let k = Bytes::from_array([
      (i % 251).to_byte(),
      (i * 17 % 251).to_byte(),
      (i / 7 % 101).to_byte(),
      b'\xAA',
      (i % 13).to_byte(),
    ])
    let sym = pool.intern(k)
    match ref_map.get(k) {
      Some(expected) => assert_eq(sym, expected)
      None => {
        assert_eq(sym.index(), ref_arr.length())
        ref_map.set(k, sym)
        ref_arr.push(k)
      }
    }
  }
  assert_eq(pool.length(), ref_arr.length())
  for i in 0..<ref_arr.length() {
    let bs = ref_arr[i]
    let sym = ref_map.get(bs).unwrap()
    assert_eq(pool.get(bs), Some(sym))
    assert_eq(pool.resolve(sym), Some(bs))
  }
  for i in 0..<200 {
    let absent = Bytes::from_array([b'\xFE', (i & 0xFF).to_byte()])
    assert_eq(pool.get(absent), None)
    assert_eq(pool.contains(absent), false)
  }
}
