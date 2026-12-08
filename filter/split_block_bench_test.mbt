///|
fn bench_sbbf_hashes(start : Int32, n : Int32) -> FixedArray[UInt64] {
  let out = FixedArray::make(n, 0UL)
  for i in 0..<n {
    out.unsafe_set(i, @hash.hash_int(start + i))
  }
  out
}

///|
/// Classic scalar Kirsch-Mitzenmacher Bloom filter (k=7 probes across full bit
/// array) for apples-to-apples comparison against SplitBlockBloom.
priv struct ClassicBloom {
  words : FixedArray[Int32]
  bit_mask : Int32
}

///|
fn ClassicBloom::new(num_words : Int32) -> ClassicBloom {
  { words: FixedArray::make(num_words, 0), bit_mask: (num_words << 5) - 1, }
}

///|
fn ClassicBloom::insert_hash(self : ClassicBloom, h : UInt64) -> Unit {
  let h1 = h.to_int()
  let h2 = (h >> 32).to_int() | 1
  let mask = self.bit_mask
  let words = self.words
  let mut cur = h1
  for _ in 0..<7 {
    let bit = cur & mask
    let wi = bit >> 5
    words.unsafe_set(wi, words.unsafe_get(wi) | (1 << (bit & 31)))
    cur = cur + h2
  }
}

///|
fn ClassicBloom::contains_hash(self : ClassicBloom, h : UInt64) -> Bool {
  let h1 = h.to_int()
  let h2 = (h >> 32).to_int() | 1
  let mask = self.bit_mask
  let words = self.words
  let mut cur = h1
  for _ in 0..<7 {
    let bit = cur & mask
    let wi = bit >> 5
    if (words.unsafe_get(wi) & (1 << (bit & 31))) == 0 {
      return false
    }
    cur = cur + h2
  }
  true
}

///|
test "bench_sbbf_insert_hash_10000" (b : @bench.T) {
  let hashes = bench_sbbf_hashes(0, 10000)
  let bf = @filter.SplitBlockBloom(expected_items=10000, fp_rate=0.01)
  b.bench(fn() {
    bf.clear()
    for i in 0..<hashes.length() {
      bf.insert_hash(hashes.unsafe_get(i))
    }
    b.keep(bf.num_blocks())
  })
}

///|
test "bench_classic_bloom_insert_hash_10000" (b : @bench.T) {
  let hashes = bench_sbbf_hashes(0, 10000)
  let bf = ClassicBloom::new(4096)
  b.bench(fn() {
    bf.words.fill(0)
    for i in 0..<hashes.length() {
      bf.insert_hash(hashes.unsafe_get(i))
    }
    b.keep(bf.bit_mask)
  })
}

///|
test "bench_sbbf_contains_hash_hit_10000" (b : @bench.T) {
  let hashes = bench_sbbf_hashes(0, 10000)
  let bf = @filter.SplitBlockBloom(expected_items=10000, fp_rate=0.01)
  for h in hashes {
    bf.insert_hash(h)
  }
  b.bench(fn() {
    let mut hits = 0
    for i in 0..<hashes.length() {
      if bf.contains_hash(hashes.unsafe_get(i)) {
        hits += 1
      }
    }
    b.keep(hits)
  })
}

///|
test "bench_classic_bloom_contains_hash_hit_10000" (b : @bench.T) {
  let hashes = bench_sbbf_hashes(0, 10000)
  let bf = ClassicBloom::new(4096)
  for h in hashes {
    bf.insert_hash(h)
  }
  b.bench(fn() {
    let mut hits = 0
    for i in 0..<hashes.length() {
      if bf.contains_hash(hashes.unsafe_get(i)) {
        hits += 1
      }
    }
    b.keep(hits)
  })
}

///|
test "bench_sbbf_contains_hash_miss_10000" (b : @bench.T) {
  let inserted = bench_sbbf_hashes(0, 10000)
  let probes = bench_sbbf_hashes(10000, 10000)
  let bf = @filter.SplitBlockBloom(expected_items=10000, fp_rate=0.01)
  for h in inserted {
    bf.insert_hash(h)
  }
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
test "bench_classic_bloom_contains_hash_miss_10000" (b : @bench.T) {
  let inserted = bench_sbbf_hashes(0, 10000)
  let probes = bench_sbbf_hashes(10000, 10000)
  let bf = ClassicBloom::new(4096)
  for h in inserted {
    bf.insert_hash(h)
  }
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
test "bench_flat_hash_set_contains_miss_10000" (b : @bench.T) {
  let set : @flat_map.FlatHashSet[Int32] = FlatHashSet([], capacity=10000)
  for i in 0..<10000 {
    ignore(set.insert(i))
  }
  b.bench(fn() {
    let mut hits = 0
    for i in 10000..<20000 {
      if set.contains(i) {
        hits += 1
      }
    }
    b.keep(hits)
  })
}

///|
test "bench_sbbf_contains_int_miss_10000" (b : @bench.T) {
  let bf = @filter.SplitBlockBloom(expected_items=10000, fp_rate=0.01)
  for i in 0..<10000 {
    bf.insert_int(i)
  }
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
test "bench_sbbf_l3_hit_10000_of_1m" (b : @bench.T) {
  // 2 MiB filter (exceeds L2 cache) — single cache-line probe per hit
  let bf = @filter.SplitBlockBloom::from_blocks(65536)
  for i in 0..<10000 {
    bf.insert_int(i)
  }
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
test "bench_classic_bloom_l3_hit_10000_of_1m" (b : @bench.T) {
  // 2 MiB classic Bloom filter — 7 scattered cache lines per hit
  let bf = ClassicBloom::new(524288)
  for i in 0..<10000 {
    bf.insert_hash(@hash.hash_int(i))
  }
  b.bench(fn() {
    let mut hits = 0
    for i in 0..<10000 {
      if bf.contains_hash(@hash.hash_int(i)) {
        hits += 1
      }
    }
    b.keep(hits)
  })
}
