///|
test "bench_small_vec4_push4_inline" (b : @bench.T) {
  b.bench(fn() {
    let v : @small_vec.SmallVec4[Int32] = @small_vec.SmallVec4::new()
    v.push(1)
    v.push(2)
    v.push(3)
    v.push(4)
    b.keep(v.get(3))
  })
}

///|
test "bench_array_push4_core" (b : @bench.T) {
  b.bench(fn() {
    let v : Array[Int32] = []
    v.push(1)
    v.push(2)
    v.push(3)
    v.push(4)
    b.keep(v.get(3))
  })
}

///|
test "bench_small_vec8_push8_inline" (b : @bench.T) {
  b.bench(fn() {
    let v : @small_vec.SmallVec8[Int32] = @small_vec.SmallVec8::new()
    for i in 0..<8 {
      v.push(i)
    }
    b.keep(v.get(7))
  })
}

///|
test "bench_array_push8_core" (b : @bench.T) {
  b.bench(fn() {
    let v : Array[Int32] = []
    for i in 0..<8 {
      v.push(i)
    }
    b.keep(v.get(7))
  })
}

///|
test "bench_small_bitset_inline_ops" (b : @bench.T) {
  b.bench(fn() {
    let s = @small_vec.SmallBitSet::new()
    for i in 0..<16 {
      ignore(s.insert(i * 3))
    }
    b.keep(s.count_ones())
  })
}

///|
test "bench_map_int_set_core" (b : @bench.T) {
  b.bench(fn() {
    let s : Map[Int32, Unit] = Map([])
    for i in 0..<16 {
      s[i * 3] = ()
    }
    b.keep(s.length())
  })
}
