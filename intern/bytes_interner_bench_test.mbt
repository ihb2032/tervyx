///|
fn bench_bytes_corpus(n : Int32) -> (Bytes, Array[(Int32, Int32)]) {
  let raw : Array[Byte] = Array(capacity=n * 18)
  let spans : Array[(Int32, Int32)] = Array(capacity=n)
  for i in 0..<n {
    let start = raw.length()
    // "hdr_token_XXXX" (14-16 bytes)
    for b in b"hdr_token_" {
      raw.push(b)
    }
    let d3 = (i / 1000 % 10 + 48).to_byte()
    let d2 = (i / 100 % 10 + 48).to_byte()
    let d1 = (i / 10 % 10 + 48).to_byte()
    let d0 = (i % 10 + 48).to_byte()
    raw.push(d3)
    raw.push(d2)
    raw.push(d1)
    raw.push(d0)
    let end = raw.length()
    spans.push((start, end))
    raw.push(b'\x00')
  }
  (Bytes::from_array(raw), spans)
}

///|
test "bench_bytes_interner_hit_views_1000" (b : @bench.T) {
  let (buf, spans) = bench_bytes_corpus(1000)
  let pool = @intern.BytesInterner([], capacity=1000)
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
test "bench_core_map_bytes_hit_views_1000" (b : @bench.T) {
  let (buf, spans) = bench_bytes_corpus(1000)
  let map : Map[Bytes, Int32] = Map([], capacity=1000)
  let arr : Array[Bytes] = Array(capacity=1000)
  for sp in spans {
    let bs = buf[sp.0:sp.1].to_owned()
    let id = arr.length()
    arr.push(bs)
    map.set(bs, id)
  }
  b.bench(fn() {
    let mut acc = 0
    for i in 0..<spans.length() {
      let sp = spans.unsafe_get(i)
      let bs = buf[sp.0:sp.1].to_owned()
      let id = match map.get(bs) {
        Some(v) => v
        None => {
          let nid = arr.length()
          arr.push(bs)
          map.set(bs, nid)
          nid
        }
      }
      acc += id
    }
    b.keep(acc)
  })
}

///|
test "bench_bytes_interner_insert_unique_1000" (b : @bench.T) {
  let (buf, spans) = bench_bytes_corpus(1000)
  b.bench(fn() {
    let pool = @intern.BytesInterner([], capacity=1000)
    for i in 0..<spans.length() {
      let sp = spans.unsafe_get(i)
      ignore(pool.intern(buf[sp.0:sp.1]))
    }
    b.keep(pool.length())
  })
}

///|
test "bench_core_map_bytes_unique_1000" (b : @bench.T) {
  let (buf, spans) = bench_bytes_corpus(1000)
  b.bench(fn() {
    let map : Map[Bytes, Int32] = Map([], capacity=1000)
    let arr : Array[Bytes] = Array(capacity=1000)
    for i in 0..<spans.length() {
      let sp = spans.unsafe_get(i)
      let bs = buf[sp.0:sp.1].to_owned()
      if !map.contains(bs) {
        let nid = arr.length()
        arr.push(bs)
        map.set(bs, nid)
      }
    }
    b.keep(arr.length())
  })
}
