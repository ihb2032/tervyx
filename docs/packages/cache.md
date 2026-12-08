# `ihb2032/tervyx/cache` — Bounded Caching & Frequency Sketches (`TinyLfuSketch`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

Admission-controlled caches (W-TinyLFU, S3-FIFO variants) and streaming heavy-hitter
detectors need approximate per-key access counts in fixed memory without storing
keys or allocating per-entry map nodes. `ihb2032/tervyx/cache` starts with
`@cache.TinyLfuSketch`:

- **Cross-language design influences**:
  - **Java Caffeine (`FrequencySketch` / Einziger-Friedman W-TinyLFU)**: 4-bit
    saturating Count-Min Sketch (`0..=15`) with automatic halving aging once
    recorded increments reach `10 * capacity()`, preventing stale hot items from
    monopolizing frequency estimates indefinitely.
  - **Caffeine 3.x cache-line blocking**: instead of touching 4 scattered random
    words per operation, each key maps to a single 32-byte (4 × 64-bit word)
    block holding its 4 independent rows, reducing both cache misses (4 -> 1)
    and hash multiplications (6 -> 2).
- **Tradeoffs**:
  - As a probabilistic Count-Min Sketch, `estimate` does not undercount prior to
    aging (`estimate(k) >= min(true_count(k), 15)`), while rare hash collisions
    can slightly overestimate cold keys — an ideal tradeoff for cache admission
    at ~`8 bytes` per capacity unit (`16` counters per 64-bit word).

## 2. MoonBit Data Layout & Multi-Backend Optimization

- **`wasm`, `wasm-gc`, `native` (`cache/tiny_lfu_64.mbt`)**:
  - Backed by `FixedArray[UInt64]` with length `words` (power of two `>= 8`),
    grouped into `words / 4` contiguous 32-byte blocks (`block_mask = (words >> 2) - 1`).
  - `increment_hash32` and `estimate_hash32` derive `s = spread32(h)` and
    `lanes = (s ^ LANE_SEED) * LANE_SEED` using two 32-bit multiplications, then
    access `table[base + 0..4]` inside one CPU cache line.
- **`js` (`cache/tiny_lfu_js.mbt`)**:
  - Backed by `FixedArray[UInt32]` of length `words * 2` (8 contiguous 32-bit
    words per logical 32-byte block), staying **bit-exact** with `cache/tiny_lfu_64.mbt`
    across `increment`, `increment_hash32`, `increment_hash`, `estimate*`, and
    `reset_halve` while eliminating `BigInt` allocations on V8.
- **Popcnt-free 4× unrolled SWAR `reset_halve()`**:
  - Because `native` builds do not assume `-mpopcnt`, calling `UInt64::popcnt()`
    in the aging loop fell back to software helper calls (`1.72 µs` for 16,384
    counters). Accumulating 4 masked odd-bit words (`w & 0x1111...`) per
    iteration keeps each nibble in `0..=4` (zero carry), allowing a single SWAR
    byte-fold multiply to count 64 odd counters (32 on `js`) per iteration —
    accelerating `reset_halve_1024` by **2.92×** on `native` (`1.72 µs` ->
    **`589.11 ns`**) and **1.83×** on `js` (`3.42 µs` -> **`1.87 µs`**).

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`cache/cache_common.mbt` + `cache/proof.mbtp`, `proof_enabled = true`)**:
  - `clamp_sketch_cap`: proves clamping into `[8, 2^26]`.
  - `grow_sketch_pow2` & `sketch_table_words`: proves termination via
    `sketch_grow_measure` and guarantees `words` stays within `[8, 2^26]` and
    covers requested `capacity`.
  - `sketch_sample_size`: proves `sample_size == words * 10` without signed
    32-bit overflow (`80 <= sample <= 671,088,640`).
  - `sketch_min4`: proves the returned Count-Min estimate is less than or equal
    to each of the 4 row counters and equals at least one of them.
  - `sketch_halved_size`: proves post-aging sample counts stay in
    `[0, cur_size / 2]`.
  - Scope note: `TinyLfuSketch` contains `mut size`, which `moonc-prove
    1.0.0-rc1` (`[4207]`) does not yet allow inside contracted methods. End-to-end
    saturation, aging, Zipf separation, and cross-backend bit-exactness are
    verified by unit tests with 100% line coverage across the 4 targets.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/cache --target all --release`.

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_tiny_lfu_increment_1000` | `7.00 µs` | `6.54 µs` | `10.15 µs` | `4.90 µs` |
| `bench_core_map_freq_increment_1000` | `45.73 µs` | `17.28 µs` | `26.04 µs` | `16.99 µs` |
| `bench_tiny_lfu_estimate_1000` | `4.38 µs` | `4.08 µs` | `4.73 µs` | `2.62 µs` |
| `bench_core_map_freq_lookup_1000` | `6.84 µs` | `4.07 µs` | `4.10 µs` | `3.01 µs` |
| `bench_tiny_lfu_reset_halve_1024` (16,384 counters) | `747.19 ns` | `792.71 ns` | `1.87 µs` | `589.11 ns` |

### Takeaways & Guidance

- **Frequency updates (`increment_hash32`)**: Beats `core/Map` frequency
  counting across the 4 targets (**6.53×** on `wasm`, **3.47×** on `native`,
  **2.64×** on `wasm-gc`, **2.57×** on `js`) in fixed 8 KiB memory with zero
  heap allocations.
- **Frequency lookups (`estimate_hash32`)**: Reaches **`2.62 ns`** per 4-row
  query on `native` (**1.15×** faster than `core/Map`), **`4.38 ns`** on `wasm`
  (**1.56×** faster than `core/Map`), and matches `core/Map` on `wasm-gc`.
- **Periodic aging (`reset_halve`)**: Halves 16,384 four-bit counters in
  **`589.11 ns`** on `native` (~`0.036 ns`/counter) and **`1.87 µs`** on `js`.
