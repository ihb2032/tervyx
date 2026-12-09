///|
test "symbol_null_order_and_traits" {
  let null_sym = @intern.Symbol::null()
  let def_sym : @intern.Symbol = Default::default()
  assert_eq(null_sym, def_sym)
  assert_true(null_sym.is_null())
  assert_eq(null_sym.index(), -1)

  let pool = @intern.StringInterner([])
  let s0 = pool.intern("zero")
  let s1 = pool.intern("one")
  assert_eq(s0.is_null(), false)
  assert_eq(s0.index(), 0)
  assert_eq(s1.index(), 1)
  assert_true(null_sym < s0)
  assert_true(s0 < s1)
  assert_true(s0 != s1)
  // Symbol implements Hash & Eq so it works as a Map key directly
  let m : Map[@intern.Symbol, Int32] = Map([(s0, 100), (s1, 200)])
  assert_eq(m.get(s0), Some(100))
  assert_eq(m.get(s1), Some(200))
  assert_eq(m.get(null_sym), None)
  debug_inspect(null_sym, content="{ raw: 0 }")
}

///|
test "string_interner_empty_default_and_slice_views" {
  let empty : @intern.StringInterner = Default::default()
  assert_true(empty.is_empty())
  assert_eq(empty.length(), 0)
  assert_eq(empty.capacity(), 0)
  assert_eq(empty.get("missing"), None)
  assert_eq(empty.contains("missing"), false)
  assert_eq(empty.resolve(@intern.Symbol::null()), None)
  assert_eq(empty.contains_symbol(@intern.Symbol::null()), false)
  empty.clear()
  empty.reserve(0)
  empty.reserve(-5)
  let dst : Array[(@intern.Symbol, String)] = []
  empty.append_to(dst)
  assert_eq(dst, [])
  assert_eq(empty.to_array(), [])

  // Negative capacity clamps cleanly to 0
  let neg = @intern.StringInterner([], capacity=-10)
  assert_eq(neg.capacity(), 0)

  // Intern sliced StringViews (odd, even, empty, non-zero start, Unicode)
  let pool = @intern.StringInterner([])
  let src = "prefix_a_ab_abc_abcd_你好世界🌍_suffix"
  let s_empty = pool.intern("")
  let s_a = pool.intern(src[7:8])
  let s_ab = pool.intern(src[9:11])
  let s_abc = pool.intern(src[12:15])
  let s_abcd = pool.intern(src[16:20])
  let s_uni = pool.intern("你好世界🌍")

  assert_eq(pool.length(), 6)
  assert_eq(pool.intern(""), s_empty)
  assert_eq(pool.intern("a"), s_a)
  assert_eq(pool.intern("ab"), s_ab)
  assert_eq(pool.intern("abc"), s_abc)
  assert_eq(pool.intern("abcd"), s_abcd)
  assert_eq(pool.intern("你好世界🌍"), s_uni)

  assert_eq(pool.get("abc"), Some(s_abc))
  assert_eq(pool.get("nope"), None)
  assert_true(pool.contains("你好世界🌍"))
  assert_eq(pool.contains("nope"), false)
  assert_eq(pool.resolve(s_uni), Some("你好世界🌍"))
  assert_true(pool.contains_symbol(s_uni))

  // Symbol from a larger pool is rejected safely by a smaller pool
  assert_eq(empty.resolve(s_uni), None)
  assert_eq(empty.contains_symbol(s_uni), false)
}

///|
test "string_interner_intern_string_growth_reserve_and_clear" {
  // Start from empty and grow via intern_string across multiple rehashes
  let pool = @intern.StringInterner([])
  let syms : Array[@intern.Symbol] = []
  for i in 0..<60 {
    let s = "owned_" + i.to_string()
    let sym = pool.intern_string(s)
    assert_eq(sym.index(), i)
    syms.push(sym)
  }
  assert_eq(pool.length(), 60)
  // Re-interning hits existing symbols
  for i in 0..<60 {
    let s = "owned_" + i.to_string()
    assert_eq(pool.intern_string(s), syms[i])
    assert_eq(pool.intern(s), syms[i])
    assert_eq(pool.resolve(syms[i]), Some(s))
  }

  // Reserve smaller than current max_load (no-op) and larger (grows)
  let cap_before = pool.capacity()
  pool.reserve(1)
  assert_eq(pool.capacity(), cap_before)
  pool.reserve(500)
  assert_true(pool.capacity() >= 560)
  for i in 0..<60 {
    assert_eq(pool.get("owned_" + i.to_string()), Some(syms[i]))
  }

  // Clear preserves capacity and resets length to 0
  let cap_after_reserve = pool.capacity()
  pool.clear()
  assert_true(pool.is_empty())
  assert_eq(pool.capacity(), cap_after_reserve)
  assert_eq(pool.get("owned_0"), None)
  let fresh = pool.intern("reused")
  assert_eq(fresh.index(), 0)
  assert_eq(pool.resolve(fresh), Some("reused"))
}

///|
test "string_interner_constructors_iteration_eq_and_debug" {
  let a = @intern.StringInterner::from_array(
    ["alpha", "beta", "alpha", "gamma"],
    capacity=10,
  )
  let b = @intern.StringInterner::from_array(["alpha", "beta", "gamma"])
  let views : Array[StringView] = ["alpha", "beta", "gamma"]
  let c = @intern.StringInterner::from_iter(views.iter())
  assert_eq(a, b)
  assert_eq(b, c)
  assert_eq(a.length(), 3)

  let diff_len = @intern.StringInterner::from_array(["alpha", "beta"])
  let diff_val = @intern.StringInterner::from_array(["alpha", "BETA", "gamma"])
  assert_true(a != diff_len)
  assert_true(a != diff_val)

  // each / iter / iter2 / symbols / strings / append_to / to_array
  let via_each : Array[(@intern.Symbol, String)] = []
  a.each((sym, s) => via_each.push((sym, s)))
  let via_iter = a.iter().collect()
  let via_iter2 : Array[(@intern.Symbol, String)] = []
  for sym, s in a.iter2() {
    via_iter2.push((sym, s))
  }
  let via_syms = a.symbols().collect()
  let via_strs = a.strings().collect()
  let via_arr = a.to_array()

  assert_eq(via_each, via_iter)
  assert_eq(via_iter, via_iter2)
  assert_eq(via_iter, via_arr)
  assert_eq(via_syms.length(), 3)
  assert_eq(via_strs, ["alpha", "beta", "gamma"])

  let dst : Array[(@intern.Symbol, String)] = []
  a.append_to(dst)
  assert_eq(dst, via_arr)

  debug_inspect(
    @intern.StringInterner::from_array(["x", "y"]),
    content="<StringInterner: [\"x\", \"y\"]>",
  )
}

///|
test "string_interner_stress_2000_unique_and_lookup_model" {
  let pool = @intern.StringInterner([])
  let ref_map : Map[String, @intern.Symbol] = Map([])
  let ref_arr : Array[String] = []
  for i in 0..<2000 {
    let key = "sym_key_" +
      (i % 700).to_string() +
      "_" +
      (i * 13 % 97).to_string()
    let sym = pool.intern(key)
    match ref_map.get(key) {
      Some(expected) => assert_eq(sym, expected)
      None => {
        assert_eq(sym.index(), ref_arr.length())
        ref_map.set(key, sym)
        ref_arr.push(key)
      }
    }
  }
  assert_eq(pool.length(), ref_arr.length())
  for i in 0..<ref_arr.length() {
    let s = ref_arr[i]
    let sym = ref_map.get(s).unwrap()
    assert_eq(pool.get(s), Some(sym))
    assert_eq(pool.resolve(sym), Some(s))
  }
  for i in 0..<300 {
    assert_eq(pool.get("absent_" + i.to_string()), None)
    assert_eq(pool.contains("absent_" + i.to_string()), false)
  }
}
