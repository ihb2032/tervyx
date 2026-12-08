# `ihb2032/tervyx/cache` — Bounded Caching & Frequency Sketches (`TinyLfuSketch`, `LruCache`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

Bounded in-memory caches and admission filters must deliver predictable `O(1)`
hits, evictions, and frequency updates in fixed memory without per-entry node
allocations or rehash latency spikes. `ihb2032/tervyx/cache` currently provides
two complementary primitives:

- **`@cache.LruCache[K, V]`** + **`#valtype @cache.CacheStats`**:
  - **Cross-language design influences**:
    - **Flat SoA pool + intrusive `Int32` doubly-linked list** (systems C++ /
      Rust `lru` slab pattern): stores entries in pre-allocated
      `UninitializedArray[K]` / `UninitializedArray[V]` plus flat
      `FixedArray[Int32]` `prev` / `next` link arrays, avoiding per-node GC
      allocations on both hits and steady-state evictions.
    - **Tombstone-free backward-shift open addressing** (Robin Hood /
      backward-shift deletion at `<= 50%` load factor): reuses the LRU victim
      slot in place and shifts displaced neighbors backward on eviction so probe
      chains stay short without triggering full-table rehashes.
    - **OCaml Jane Street `Core`**: single-lookup `change(k, (V?) -> V?)` and
      `update(k, (V?) -> V)`.
    - **Go `Append` buffer reuse**: `append_to(dst)` and `drain_into(dst)` export
      entries in MRU-to-LRU order without intermediate arrays.
  - **Tradeoffs**:
    - `LruCache` favors strict recency ordering and low per-hit overhead
      (`4.28 ns` on `native`), while `S3FifoCache` (planned next) targets
      scan-heavy workloads where one-hit scans would otherwise flush an LRU
      working set.
- **`@cache.TinyLfuSketch`**:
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

### `LruCache[K, V]`

- **Zero-allocation fixed SoA layout (`cache/lru_cache.mbt`)**:
  - `keys : UninitializedArray[K]` and `vals : UninitializedArray[V]` of length
    `max_cap` avoid `Option[K]` / `Option[V]` tag overhead.
  - `hashes`, `prev`, `next` (`FixedArray[Int32]` of length `max_cap`) hold
    cached 32-bit hashes and intrusive MRU..LRU links (`-1` sentinel).
  - `(bucket_slots, bucket_hashes)` (`FixedArray[Int32]`, length
    `index_cap >= 2 * max_cap`, power of two `>= 16`, or a 1-slot empty sentinel
    when `max_cap == 0`) eliminate `len > 0` branches on lookup paths and keep
    hash load factor `<= 50%`.
- **Per-backend optimizations**:
  - **Zero-`BigInt` split-`Int32` stats counters (`js`)**: storing `hits`,
    `misses`, and `evictions` as 30-bit/high-bit `Int32` pairs
    (`STAT_CARRY = 1 << 30`) keeps `get` and eviction hot paths on pure 32-bit
    Smi arithmetic on V8 instead of allocating `BigInt.asUintN(64, ...)` per hit,
    combining into exact `Int64` fields in `#valtype CacheStats`.
  - **Direct `Hash::hash(key)` + inlined home-bucket fast path**: avoids
    redundant secondary hash mixing (since MoonBit's `Hash::hash` already
    finalizes xxHash32) and checks home bucket `h & index_mask` inline before
    falling back to `find_slot_probe` on hash collisions.
  - **Non-inlined `promote_non_head` + specialized `promote_tail_to_front`**:
    keeps `LruCache::get` compact for `wasm-gc` and `native` register allocation
    while handling steady-state tail reuse in `set` / `set_evicting` without
    redundant head/tail branches.

### `TinyLfuSketch`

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

- **Colocated Why3/Z3 formal verification (`cache/cache_common.mbt` + `cache/proof.mbtp`, `proof_enabled = true`, 10 proved goals)**:
  - `TinyLfuSketch` (6 goals):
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
  - `LruCache` (4 goals):
    - `clamp_cache_cap`: proves clamping into `[0, 2^27]`.
    - `grow_cache_index` & `cache_index_cap`: proves termination via
      `cache_index_measure` and guarantees `index_cap >= 16`, `index_cap >= 2 * max_cap`
      (`<= 50%` load factor), and `index_cap <= 2^29` without overflow.
    - `cache_probe_dist`: proves wrap-around probe distance stays in `[0, cap)`
      with exact modular equivalence for backward-shift deletion.
  - Scope note: `LruCache` and `TinyLfuSketch` contain `mut` fields, which
    `moonc-prove 1.0.0-rc1` (`[4207]`) does not yet allow inside contracted
    methods. End-to-end recency, collision-chain backward shifting, 10,000-step
    differential fuzzing against an ordered reference model, saturation, aging,
    and cross-backend parity are verified by unit tests with 100% line coverage
    across the 4 targets.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/cache --target all --release`.

### `LruCache[Int32, Int32]` (capacity 256, 1,000 operations/run)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_lru_cache_hit_1000` | `6.98 µs` | `9.34 µs` | `9.75 µs` | `4.28 µs` |
| `bench_core_map_lru_sim_hit_1000` | `65.05 µs` | `38.00 µs` | `55.73 µs` | `29.27 µs` |
| `bench_lru_cache_peek_1000` | `5.74 µs` | `4.63 µs` | `6.09 µs` | `2.63 µs` |
| `bench_core_map_lookup_1000` | `5.77 µs` | `2.91 µs` | `4.81 µs` | `3.03 µs` |
| `bench_lru_cache_evict_churn_1000` | `36.75 µs` | `14.58 µs` | `30.66 µs` | `15.05 µs` |
| `bench_core_map_lru_evict_churn_1000` | `207.48 µs` | `72.00 µs` | `110.78 µs` | `72.31 µs` |

### `TinyLfuSketch` (capacity 1,024, 1,000 operations/run)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_tiny_lfu_increment_1000` | `7.00 µs` | `6.54 µs` | `10.15 µs` | `4.90 µs` |
| `bench_core_map_freq_increment_1000` | `45.73 µs` | `17.28 µs` | `26.04 µs` | `16.99 µs` |
| `bench_tiny_lfu_estimate_1000` | `4.38 µs` | `4.08 µs` | `4.73 µs` | `2.62 µs` |
| `bench_core_map_freq_lookup_1000` | `6.84 µs` | `4.07 µs` | `4.10 µs` | `3.01 µs` |
| `bench_tiny_lfu_reset_halve_1024` (16,384 counters) | `747.19 ns` | `792.71 ns` | `1.87 µs` | `589.11 ns` |

### Takeaways & Guidance

- **`LruCache` hits (`get` with MRU promotion)**: Beats `core/Map` LRU
  simulation across the 4 targets (**9.32×** on `wasm`, **6.84×** on `native`
  at `4.28 ns`/hit, **5.72×** on `js`, **4.07×** on `wasm-gc`).
- **`LruCache` steady-state eviction churn (`set_evicting`)**: Reuses the victim
  slot in place with zero heap allocation, beating `core/Map` LRU churn by
  **5.65×** on `wasm`, **4.94×** on `wasm-gc`, **4.80×** on `native`
  (`15.05 ns`/evict-insert), and **3.61×** on `js`.
- **`LruCache` non-promoting lookup (`peek`)**: Reaches **`2.63 ns`** on
  `native` (**1.15×** faster than `core/Map::get`) and **`5.74 ns`** on `wasm`
  (**1.01×**).
- **`TinyLfuSketch` frequency updates (`increment_hash32`)**: Beats `core/Map`
  frequency counting across the 4 targets (**6.53×** on `wasm`, **3.47×** on
  `native`, **2.64×** on `wasm-gc`, **2.57×** on `js`) in fixed 8 KiB memory
  with zero heap allocations.
- **`TinyLfuSketch` aging (`reset_halve`)**: Halves 16,384 four-bit counters in
  **`589.11 ns`** on `native` (~`0.036 ns`/counter) and **`1.87 µs`** on `js`.
