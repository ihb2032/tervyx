# `ihb2032/tervyx/filter`

Compact probabilistic membership filters designed for single-cache-line lookups
and portable wire serialization, starting with `SplitBlockBloom`:

- **`SplitBlockBloom`**: 256-bit (32-byte) Split-Block Bloom Filter compatible
  with the Apache Parquet / Arrow SBBF wire specification. Each key probes 8
  salted 32-bit lanes inside a single half-cache-line block with short-circuit
  negative rejection, bitwise `union_with` / `intersect_with`, little-endian
  `to_bytes` / `from_bytes`, and zero-`BigInt` 32-bit `mix64` integer hashing on
  `js`.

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
