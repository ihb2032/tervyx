# `ihb2032/tervyx/filter`

Compact probabilistic membership filters designed for single-cache-line lookups
and portable wire serialization:

- **`SplitBlockBloom`**: dynamic 256-bit (32-byte) Split-Block Bloom Filter
  compatible with the Apache Parquet / Arrow SBBF wire specification. Each key
  probes 8 salted 32-bit lanes inside a single half-cache-line block with
  short-circuit negative rejection, bitwise `union_with` / `intersect_with`,
  little-endian `to_bytes` / `from_bytes`, and zero-`BigInt` 32-bit `mix64`
  integer hashing on `js`.
- **`BinaryFuse8` & `BinaryFuse16`**: immutable 3-wise Binary Fuse Filters
  (Graf & Lemire 2022) constructed offline via linear-time 3-hypergraph peeling
  with automatic key deduplication and deterministic seed retries. Achieve
  `~9` bits/key at `~0.39%` FPR (`BinaryFuse8`) and `~18` bits/key at
  `~0.0015%` FPR (`BinaryFuse16`), answering membership queries in 3 array
  loads + 2 XORs with portable `"BF08"` / `"BF16"` serialization.

See [docs/packages/filter.md](../docs/packages/filter.md) for layout details,
Why3/Z3 formal verification, and 4-backend benchmarks.

## Usage

### Single-Cache-Line Membership & Parquet-Compatible Round-Trip

```mbt check
///|
test {
  let bf = @filter.SplitBlockBloom(expected_items=1000, fp_rate=0.01)
  bf.insert_string("parquet")
  bf.insert_bytes(b"arrow")
  bf.insert_int(42)

  assert_true(bf.contains_string("parquet"))
  assert_true(bf.contains_bytes(b"arrow"))
  assert_true(bf.contains_int(42))

  // Little-endian 32-byte blocks round-trip cleanly with zero header overhead.
  let raw = bf.to_bytes()
  assert_eq(@filter.SplitBlockBloom::from_bytes(raw), Some(bf))
}
```

### Static Ultra-Compact `BinaryFuse8` & `BinaryFuse16`

```mbt check
///|
test {
  let f8 = @filter.BinaryFuse8::from_strings(["alpha", "beta", "gamma"]).unwrap()
  assert_eq(f8.length(), 3)
  assert_true(f8.contains_string("alpha"))
  assert_eq(@filter.BinaryFuse8::from_bytes(f8.to_bytes()), Some(f8))

  let f16 = @filter.BinaryFuse16::from_ints([10, 20, 30, 40]).unwrap()
  assert_true(f16.contains_int(30))
  assert_eq(@filter.BinaryFuse16::from_bytes(f16.to_bytes()), Some(f16))
}
```
