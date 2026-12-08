# `ihb2032/tervyx/cache`

Bounded high-hit-rate caching primitives, starting with `TinyLfuSketch` — a
cache-line-blocked 4-bit Count-Min frequency sketch with periodic halving aging
modeled after Java Caffeine's `FrequencySketch` (W-TinyLFU).

See [docs/packages/cache.md](../docs/packages/cache.md) for memory layout,
Why3/Z3 formal verification, and 4-backend benchmarks.

## How It Works

- **Cache-line-blocked 4-row layout**: `TinyLfuSketch` packs 4 independent
  hash rows into a single 32-byte (4 × 64-bit word) cache block per key
  (`wasm`, `wasm-gc`, `native`), or 8 contiguous zero-`BigInt` 32-bit words on
  `js` with identical bit-exact estimates across targets.
- **4-bit saturating counters & periodic halving**: each counter saturates at
  `15`. When `add_count()` reaches `sample_size()` (`10 * capacity()`),
  `reset_halve()` halves counters in place via 4× unrolled SWAR bit masking so
  historical spikes decay naturally as access patterns shift.

## Usage

### Frequency Admission & Aging (`TinyLfuSketch`)

```mbt check
///|
test {
  let sketch = @cache.TinyLfuSketch(capacity=64)
  for _ in 0..<8 {
    sketch.increment("popular")
  }
  sketch.increment("one-hit")

  assert_true(sketch.estimate("popular") >= 8)
  assert_true(sketch.estimate("popular") > sketch.estimate("one-hit"))

  // Periodic aging halves recorded frequencies (`8 -> 4`).
  sketch.reset_halve()
  assert_eq(sketch.estimate("popular"), 4)
}
```

### Pre-Hashed Fast Paths

```mbt check
///|
test {
  let sketch = @cache.TinyLfuSketch(capacity=32)
  sketch.increment_hash32(0x1234_5678U)
  sketch.increment_hash32(0x1234_5678U)
  assert_eq(sketch.estimate_hash32(0x1234_5678U), 2)

  sketch.clear()
  assert_eq(sketch.add_count(), 0)
  assert_eq(sketch.estimate_hash32(0x1234_5678U), 0)
}
```
