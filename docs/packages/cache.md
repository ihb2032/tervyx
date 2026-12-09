# `ihb2032/tervyx/cache` — Bounded Caching & Frequency Sketches (`S3FifoCache`, `LruCache`, `TinyLfuSketch`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

Bounded in-memory caches and admission filters must deliver predictable `O(1)`
hits, evictions, and frequency updates in fixed memory without per-entry node
allocations or rehash latency spikes. `ihb2032/tervyx/cache` provides three
complementary primitives sharing `#valtype @cache.CacheStats`:

- **`@cache.S3FifoCache[K, V]`** (default recommendation for mixed / scan-heavy
  workloads):
  - **Cross-language design influences**:
    - **SOSP'23 `S3-FIFO`** (Yang et al.): splits fixed capacity into a Small
      FIFO queue (~10% of capacity) to filter one-hit scans, a Main FIFO queue
      (~90% of capacity) with 2-bit saturating frequencies (`0..=3`) for
      second-chance eviction, and a fingerprint-based Ghost directory admitting
      re-accessed victims straight into Main.
    - **Zero linked-list mutation on hits**: `get` bumps a 2-bit counter packed
      in `meta[s]` and becomes read-only once saturated at `3`, outperforming
      strict-LRU promotion across the 4 targets (`3.56 ns`/hit on `native`).
    - **OCaml Jane Street `Core`** single-lookup `change` and **Go `Append`**
      `append_to` / `drain_into` (plus zero-allocation `each`).
  - **Tradeoffs**:
    - Retains hot working sets across one-hit sequential scans larger than cache
      capacity (where strict LRU drops to 0% retention), while giving up strict
      recency ordering (`peek_lru` / `pop_lru` belong to `LruCache`).
- **`@cache.LruCache[K, V]`**:
  - **Cross-language design influences**:
    - **Flat SoA pool + intrusive `Int32` doubly-linked list** (systems C++ /
      Rust `lru` slab pattern) with **tombstone-free backward-shift open
      addressing** at `<= 50%` load factor.
    - **OCaml Jane Street `Core`** `change` and **Go `Append`**
      `append_to` / `drain_into` (plus zero-allocation `each`).
  - **Tradeoffs**:
    - Provides exact deterministic MRU..LRU ordering (`peek_mru`, `peek_lru`,
      `pop_lru`) and fast steady-state eviction (`15.05 ns` on `native`), but
      one-hit scans larger than capacity can flush hot entries.
- **`@cache.TinyLfuSketch`**:
  - **Cross-language design influences**:
    - **Java Caffeine 3.x (`FrequencySketch` / W-TinyLFU)**: cache-line-blocked
      4-bit saturating Count-Min Sketch (`0..=15`) with periodic SWAR halving
      aging once increments reach `10 * capacity()`.
  - **Tradeoffs**:
    - Compact probabilistic frequency estimator (~`8 bytes` per capacity unit)
      that does not undercount prior to aging, ideal for admission control and
      heavy-hitter tracking.

## 2. MoonBit Data Layout & Multi-Backend Optimization

### `S3FifoCache[K, V]`

- **Packed queue + 2-bit frequency metadata (`cache/s3_fifo.mbt`)**:
  - Shares the flat SoA pool (`UninitializedArray` `keys`/`vals`, `FixedArray[Int32]`
    `hashes`, `prev`, `next`, plus fixed `<= 50%`-load `(bucket_slots, bucket_hashes)`
    with tombstone-free backward-shift deletion and a 1-slot empty sentinel for
    `capacity == 0`).
  - Packs queue membership (`QUEUE_SMALL = 0`, `QUEUE_MAIN = 4`) and saturating
    2-bit frequency (`0..=3`) into one `meta : FixedArray[Int32]`, so `get`
    updates at most one `Int32` (and writes nothing once `freq == 3`), while
    `remove` unlinks from Small or Main in `O(1)` time.
- **4-way set-associative FIFO Ghost directory (`ghost_table`)**:
  - Replacing a dual-array open-addressing Ghost ring + hash table (4 probe
    loops + double indirection per Small eviction) with a single contiguous
    `FixedArray[Int32]` of power-of-two 4-entry FIFO sets (16 bytes per set)
    eliminated loops and backward shifts in Ghost lookup/push and halved Ghost
    memory — speeding up `bench_s3_fifo_scan_evict_churn_1000` by **1.55×** on
    `wasm` (`51.62 µs` -> **`33.29 µs`**), **1.36×** on `js` (`56.03 µs` ->
    **`41.32 µs`**), **1.30×** on `wasm-gc` (`27.08 µs` -> **`20.81 µs`**),
    and **1.24×** on `native` (`23.63 µs` -> **`19.10 µs`**), and speeding up
    `bench_s3_fifo_mixed_hot_and_scan_1000` by **1.35×–1.61×** across the 4
    targets.
- **Zero-`BigInt` split-`Int32` stats counters (`js`) & safety**:
  - Same 30-bit/high-bit `Int32` counter pairs (`STAT_CARRY = 1 << 30`) as
    `LruCache`, keeping V8 hot paths allocation-free while exposing exact
    `Int64` fields in `#valtype CacheStats`.
  - Both `S3FifoCache` and `LruCache` track structural version counters in
    `change` to handle re-entrant callback mutations safely and reallocate
    `keys`/`vals` on `clear()` so cleared entries become immediately GC-eligible.

### `LruCache[K, V]`

- **Zero-allocation fixed SoA layout (`cache/lru_cache.mbt`)**:
  - `keys : UninitializedArray[K]` and `vals : UninitializedArray[V]` of length
    `max_cap` avoid `Option[K]` / `Option[V]` tag overhead.
  - `hashes`, `prev`, `next` (`FixedArray[Int32]`) hold cached 32-bit hashes
    and intrusive MRU..LRU links (`-1` sentinel).
  - Direct `Hash::hash(key)` + sentinel zero-cap bucket + inlined home-bucket
    fast path + non-inlined `promote_non_head` + specialized
    `promote_tail_to_front` keep `get` and steady-state eviction tight across
    the 4 targets.

### `TinyLfuSketch`

- **Shared methods (`cache/tiny_lfu_common.mbt`) + `wasm`, `wasm-gc`, `native` (`cache/tiny_lfu_64.mbt`) & `js` (`cache/tiny_lfu_js.mbt`)**:
  - Target-agnostic `TinyLfuSketch` methods (`increment`, `estimate`, `capacity`,
    `sample_size`, `add_count`, `Default`, `Debug`, etc.) live once in
    `cache/tiny_lfu_common.mbt`.
  - 32-byte (4 × `UInt64`, or 8 × `UInt32` on `js`) cache-line-blocked layout
    with bit-exact estimates and zero `BigInt` allocations on `js`.
  - Popcnt-free 4× unrolled SWAR `reset_halve()` counts 64 odd counters (32 on
    `js`) per iteration (**2.92×** faster on `native`, **1.83×** on `js`).

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`cache/cache_common.mbt` + `cache/proof.mbtp`, `proof_enabled = true`, 14 proved goals)**:
  - `TinyLfuSketch` (6 goals): `clamp_sketch_cap`, iterative `sketch_table_words`
    (proving exact `sketch_is_pow2` and 4-word block alignment),
    `sketch_sample_size`, `sketch_min4`, `sketch_halved_size`, and
    `lemma sketch_block_aligned`.
  - `LruCache` & shared index (4 goals): `clamp_cache_cap`, iterative
    `cache_index_cap` (proving exact `cache_index_is_pow2` and `<= 50%` load
    factor without overflow), `cache_probe_dist` (wrap-around backward-shift
    distance in `[0, cap)`), and `lemma cache_index_half_empty`.
  - `S3FifoCache` (4 goals):
    - `s3fifo_small_cap`: proves `small_cap == 0` when `max_cap <= 1` and
      `1 <= small_cap < max_cap` when `max_cap >= 2` (leaving `main_cap >= 1`).
    - `s3fifo_inc_freq` & `s3fifo_dec_freq`: proves saturating 2-bit frequency
      transitions stay strictly in `[0, 3]`.
    - `s3fifo_ghost_sets`: iterative power-of-two sizing proving exact
      `ghost_sets_is_pow2(sets)` and `sets * 4 >= main_cap` without overflow
      (`sets <= 2^26`).
  - Scope note: stateful cache structs contain `mut` fields, which
    `moonc-prove 1.0.0-rc1` (`[4207]`) does not yet allow inside contracted
    methods. End-to-end recency, scan-resistance, 10,000-step LRU differential
    fuzzing, 5,000-step S3-FIFO structural invariant checking, collision chains,
    and cross-backend parity are verified by unit tests with 100% line coverage
    across the 4 targets.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/cache --target all --release`.

### `S3FifoCache[Int32, Int32]` (capacity 256, 1,000 operations/run)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_s3_fifo_hit_1000` | `5.98 µs` | `5.49 µs` | `7.44 µs` | `3.56 µs` |
| `bench_s3_fifo_peek_1000` | `5.67 µs` | `4.64 µs` | `5.79 µs` | `2.39 µs` |
| `bench_s3_fifo_scan_evict_churn_1000` | `33.29 µs` | `20.81 µs` | `41.32 µs` | `19.10 µs` |
| `bench_s3_fifo_mixed_hot_and_scan_1000` | `14.80 µs` | `14.04 µs` | `19.72 µs` | `11.10 µs` |
| `bench_lru_mixed_hot_and_scan_1000` | `16.01 µs` | `13.30 µs` | `17.81 µs` | `10.78 µs` |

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

- **Read-heavy & scan-heavy workloads (`S3FifoCache`)**: Zero linked-list
  pointer updates on hits make `S3FifoCache::get` **1.17×–1.70× faster than
  `LruCache::get`** and **6.92×–10.88× faster than `core/Map` LRU simulation**
  (`3.56 ns`/hit on `native`, `5.49 ns` on `wasm-gc`, `5.98 ns` on `wasm`,
  `7.44 ns` on `js`), while 4-way set-associative Ghost filtering keeps scan
  churn at `33.29 µs` on `wasm` (**6.23×** vs `core/Map`) and `19.10 µs` on
  `native` (**3.79×**).
- **Strict recency workloads (`LruCache`)**: Beats `core/Map` LRU simulation on
  hits (**4.07×–9.32×**, `4.28 ns`/hit on `native`) and eviction churn
  (**3.61×–5.65×**, `14.58 µs` on `wasm-gc`, `15.05 µs` on `native`), with
  `peek` beating `core/Map::get` on `native` (**1.15×**) and `wasm` (**1.01×**).
- **Admission & frequency counting (`TinyLfuSketch`)**: Beats `core/Map`
  frequency updates across the 4 targets (**2.57×–6.53×**, `4.90 µs` on
  `native`) and halves 16,384 four-bit counters in `589.11 ns` on `native` and
  `1.87 µs` on `js`.
