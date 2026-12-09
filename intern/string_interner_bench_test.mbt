///|
fn bench_intern_corpus(n : Int32) -> (String, Array[(Int32, Int32)]) {
  // Build one contiguous buffer of `n` identifier tokens and record their
  // (start, end) slice ranges — simulating a lexer / JSON parser / CSV reader
  // interning slices directly from source text!
  let sb = StringBuilder()
  let spans : Array[(Int32, Int32)] = Array(capacity=n)
  for i in 0..<n {
    let start = sb.to_string().length()
    sb.write_string("ident_token_")
    sb.write_string(i.to_string())
    let end = sb.to_string().length()
    spans.push((start, end))
    sb.write_char(' ')
  }
  (sb.to_string(), spans)
}

///|
test "bench_string_interner_hit_views_1000" (b : @bench.T) {
  let (buf, spans) = bench_intern_corpus(1000)
  let pool = @intern.StringInterner([], capacity=1000)
  for sp in spans {
    ignore(pool.intern(buf[sp.0:sp.1]))
  }
  b.bench(fn() {
    let mut acc = 0
    for i in 0..<spans.length() {
      let sp = spans.unsafe_get(i)
      acc += pool.intern(buf[sp.0:sp.1]).index()
    }
    b.keep(acc)
  })
}

///|
test "bench_core_map_intern_hit_views_1000" (b : @bench.T) {
  let (buf, spans) = bench_intern_corpus(1000)
  let map : Map[String, Int32] = Map([], capacity=1000)
  let arr : Array[String] = Array(capacity=1000)
  for sp in spans {
    let s = buf[sp.0:sp.1].to_owned()
    let id = arr.length()
    arr.push(s)
    map.set(s, id)
  }
  b.bench(fn() {
    let mut acc = 0
    for i in 0..<spans.length() {
      let sp = spans.unsafe_get(i)
      // core/Map[String, Int32] requires allocating a String to look up a slice
      let s = buf[sp.0:sp.1].to_owned()
      let id = match map.get(s) {
        Some(v) => v
        None => {
          let nid = arr.length()
          arr.push(s)
          map.set(s, nid)
          nid
        }
      }
      acc += id
    }
    b.keep(acc)
  })
}

///|
test "bench_string_interner_insert_unique_1000" (b : @bench.T) {
  let (buf, spans) = bench_intern_corpus(1000)
  b.bench(fn() {
    let pool = @intern.StringInterner([], capacity=1000)
    for i in 0..<spans.length() {
      let sp = spans.unsafe_get(i)
      ignore(pool.intern(buf[sp.0:sp.1]))
    }
    b.keep(pool.length())
  })
}

///|
test "bench_core_map_intern_unique_1000" (b : @bench.T) {
  let (buf, spans) = bench_intern_corpus(1000)
  b.bench(fn() {
    let map : Map[String, Int32] = Map([], capacity=1000)
    let arr : Array[String] = Array(capacity=1000)
    for i in 0..<spans.length() {
      let sp = spans.unsafe_get(i)
      let s = buf[sp.0:sp.1].to_owned()
      if !map.contains(s) {
        let nid = arr.length()
        arr.push(s)
        map.set(s, nid)
      }
    }
    b.keep(arr.length())
  })
}

///|
test "bench_string_interner_resolve_1000" (b : @bench.T) {
  let (buf, spans) = bench_intern_corpus(1000)
  let pool = @intern.StringInterner([], capacity=1000)
  let syms : Array[@intern.Symbol] = Array(capacity=1000)
  for sp in spans {
    syms.push(pool.intern(buf[sp.0:sp.1]))
  }
  b.bench(fn() {
    let mut acc = 0
    for i in 0..<syms.length() {
      if pool.resolve(syms.unsafe_get(i)) is Some(s) {
        acc += s.length()
      }
    }
    b.keep(acc)
  })
}
