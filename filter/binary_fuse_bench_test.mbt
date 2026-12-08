///|
fn bench_bfuse_hashes(start : Int32, n : Int32) -> FixedArray[UInt64] {
  let out = FixedArray::make(n, 0UL)
  for i in 0..<n {
    out.unsafe_set(i, @hash.hash_int(start + i))
  }
  out
}

///|
test "bench_bfuse8_build_10000" (b : @bench.T) {
  let hashes = bench_bfuse_hashes(0, 10000)
  b.bench(fn() {
    let bf = @filter.BinaryFuse8::from_hashes(hashes).unwrap()
    b.keep(bf.byte_size())
  })
}

///|
test "bench_bfuse8_contains_int_hit_10000" (b : @bench.T) {
  let hashes = bench_bfuse_hashes(0, 10000)
  let bf = @filter.BinaryFuse8::from_hashes(hashes).unwrap()
  b.bench(fn() {
    let mut hits = 0
    for i in 0..<10000 {
      if bf.contains_int(i) {
        hits += 1
      }
    }
    b.keep(hits)
  })
}

///|
test "bench_bfuse8_contains_int_miss_10000" (b : @bench.T) {
  let hashes = bench_bfuse_hashes(0, 10000)
  let bf = @filter.BinaryFuse8::from_hashes(hashes).unwrap()
  b.bench(fn() {
    let mut hits = 0
    for i in 10000..<20000 {
      if bf.contains_int(i) {
        hits += 1
      }
    }
    b.keep(hits)
  })
}

///|
test "bench_bfuse8_contains_hash_miss_10000" (b : @bench.T) {
  let inserted = bench_bfuse_hashes(0, 10000)
  let probes = bench_bfuse_hashes(10000, 10000)
  let bf = @filter.BinaryFuse8::from_hashes(inserted).unwrap()
  b.bench(fn() {
    let mut hits = 0
    for i in 0..<probes.length() {
      if bf.contains_hash(probes.unsafe_get(i)) {
        hits += 1
      }
    }
    b.keep(hits)
  })
}

///|
test "bench_bfuse16_contains_int_miss_10000" (b : @bench.T) {
  let hashes = bench_bfuse_hashes(0, 10000)
  let bf = @filter.BinaryFuse16::from_hashes(hashes).unwrap()
  b.bench(fn() {
    let mut hits = 0
    for i in 10000..<20000 {
      if bf.contains_int(i) {
        hits += 1
      }
    }
    b.keep(hits)
  })
}

///|
test "bench_bfuse16_contains_hash_miss_10000" (b : @bench.T) {
  let inserted = bench_bfuse_hashes(0, 10000)
  let probes = bench_bfuse_hashes(10000, 10000)
  let bf = @filter.BinaryFuse16::from_hashes(inserted).unwrap()
  b.bench(fn() {
    let mut hits = 0
    for i in 0..<probes.length() {
      if bf.contains_hash(probes.unsafe_get(i)) {
        hits += 1
      }
    }
    b.keep(hits)
  })
}
