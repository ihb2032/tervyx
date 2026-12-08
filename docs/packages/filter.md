# `ihb2032/tervyx/filter` — Cache-Line Probabilistic Filters (`SplitBlockBloom`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

LSM-tree SSTables, columnar storage engines (Apache Parquet / Arrow), and
distributed join pushdowns rely on probabilistic set-membership filters to
reject absent keys before touching disk or large hash tables.
`ihb2032/tervyx/filter` starts with `@filter.SplitBlockBloom` (depending on
`ihb2032/tervyx/hash` with zero third-party dependencies):

- **Cross-language design influences**:
  - **Apache Parquet / Arrow / RocksDB Split-Block Bloom Filter (Putze et al. 2009)**:
    partitions the bit array into 256-bit (32-byte = 8 × 32-bit) blocks aligned
    to half an L1 cache line. Each key selects one block from the upper 32 bits
    of its 64-bit XXH64 hash (`((h >> 32) * num_blocks) >> 32`) and checks 8
    salted bit lanes inside that single block using the 8 standard Parquet odd
    salts.
  - **Parquet wire compatibility**: `to_bytes()` and `from_bytes()` serialize
    raw little-endian 32-byte blocks with zero extra header bytes, matching
    Parquet's `SplitBlockAlgorithm` wire format directly.
  - **Bitwise set algebra**: `union_with` and `intersect_with` combine
    same-sized filters in place using 8× unrolled word loops (one 256-bit block
    per iteration).
- **Tradeoffs**:
  - Compared to a classic Kirsch-Mitzenmacher Bloom filter that scatters `k = 7`
    probes across the bit array, `SplitBlockBloom` uses roughly `~10–13%` more
    bits for the same false-positive rate (due to per-block Poisson variance,
    accounted for by a `1.08×` sizing margin in `SplitBlockBloom(expected_items~, fp_rate~)`),
    in exchange for touching a single 32-byte half-cache-line per insert or
    lookup when filters exceed L1/L2 cache.
  - Unlike an exact hash set (`@flat_map.FlatHashSet`), `SplitBlockBloom`
    consumes roughly `10×` less memory (`16 KiB` vs `160+ KiB` for 10,000 keys
    at 1% FPR) with zero false negatives and bounded configurable false
    positives, while supporting `insert` / `union_with` / `intersect_with`
    (but not element deletion).

## 2. MoonBit Data Layout & Multi-Backend Optimization

- **Power-of-two shift indexing (`filter/split_block_bloom.mbt`)**:
  - `num_blocks` is a power of two in `[1, 2^25]`, allowing exact Apache Parquet
    block selection `((h >> 32) * num_blocks) >> 32` to be computed via a single
    32-bit right shift and mask `(h_hi >> block_shift) & block_mask` with zero
    64-bit multiplication across the 4 targets.
- **Unboxed `FixedArray[Int32]` storage**:
  - Storing raw 32-bit word bit patterns in `FixedArray[Int32]` avoids
    unsigned `>>> 0` Float64 coercions on `js` while lowering to direct 32-bit
    loads, stores, shifts, and multiplies on `wasm`, `wasm-gc`, and `native`.
- **Short-circuit 8-lane probing**:
  - Benchmarking branchless 8-lane probing against lane-by-lane short-circuiting
    showed short-circuit probing wins on both hits (predictable branches, less
    register pressure) and misses (most negative probes exit on lane 0–1)
    across the 4 targets.
- **Zero-`BigInt` `js` integer hashing (`filter/split_block_js.mbt` vs `filter/split_block_u64.mbt`)**:
  - On `js`, `@hash.hash_int(x)` returns a heap-allocated `BigInt` (`UInt64`).
    `filter/split_block_js.mbt` implements Stafford Mix13 (`mix64`) in pure
    32-bit `(lo, hi)` `Int32` arithmetic (`Math.imul` + `| 0`), speeding up
    `contains_int` negative lookups by **8.8×** (`1.07 ms` -> `121.89 µs`)
    while remaining bit-for-bit identical to `filter/split_block_u64.mbt` on
    `wasm`, `wasm-gc`, and `native`.

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`filter/filter_common.mbt` + `filter/proof.mbtp`, `proof_enabled = true`, 6 proved goals)**:
  - `grow_filter_pow2`: proves power-of-two doubling terminates and stays within
    `[1, 2^25]`.
  - `sbbf_num_blocks`: proves returned block counts satisfy `1 <= res <= 2^25`
    and `res >= min_blocks`.
  - `sbbf_log2_aux`: proves recursive `log2` terminates within `[1, 25]`.
  - `sbbf_block_shift`: proves shift counts stay strictly within `[0, 31]`
    (`0` when `num_blocks <= 1`, `1..31` otherwise), preventing undefined or
    wrapped shifts `>= 32`.
  - `sbbf_word_index`: proves `block_idx * 8 + lane` stays strictly within
    `[0, num_blocks * 8)` without signed 32-bit overflow.
  - `sbbf_block_bytes`: proves `num_blocks * 32` stays strictly within
    `[32, 1 GiB]` without signed 32-bit overflow.
  - Unit tests (`filter/split_block_test.mbt`, `filter/split_block_wbtest.mbt`)
    verify zero false negatives on 10,000 keys, empirical FPR `< 1.5%` at
    `fp_rate=0.01`, exact Parquet single-block bit placement, cross-backend
    bit-exact parity between `insert_int` and `insert_hash(@hash.hash_int)`,
    serialized round-trips, and the 8 short-circuit lanes with 100% line
    coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/filter --target all --release`.

`SplitBlockBloom` vs classic 7-probe scalar Bloom filter & `@flat_map.FlatHashSet` (10,000 operations):

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_sbbf_l3_hit_10000_of_1m` (2 MiB, single cache line) | `104.19 µs` | `85.61 µs` | `212.79 µs` | `65.05 µs` |
| `bench_classic_bloom_l3_hit_10000_of_1m` (2 MiB, 7 scattered probes) | `134.71 µs` | `110.43 µs` | `1.42 ms` | `73.68 µs` |
| `bench_sbbf_contains_int_miss_10000` (16 KiB) | `45.85 µs` | `33.88 µs` | `121.89 µs` | `21.10 µs` |
| `bench_flat_hash_set_contains_miss_10000` (~160+ KiB) | `98.16 µs` | `60.70 µs` | `63.27 µs` | `38.79 µs` |
| `bench_sbbf_contains_hash_miss_10000` (pre-hashed) | `32.43 µs` | `31.36 µs` | `496.20 µs` | `21.06 µs` |
| `bench_sbbf_contains_hash_hit_10000` (pre-hashed) | `64.32 µs` | `62.57 µs` | `466.27 µs` | `40.27 µs` |
| `bench_sbbf_insert_hash_10000` (pre-hashed) | `73.96 µs` | `69.38 µs` | `476.42 µs` | `43.17 µs` |

### Takeaways & Guidance

- **Out-of-L2 cache locality (`2 MiB` filter, `l3_hit_10000_of_1m`)**:
  `SplitBlockBloom` beats a classic 7-probe scalar Bloom filter across the 4
  targets — **6.67×** on `js` (`212.79 µs` vs `1.42 ms`), **1.29×** on `wasm`
  and `wasm-gc`, and **1.13×** on `native` (`65.05 µs` vs `73.68 µs`).
- **Negative-lookup fast reject vs exact hash set (`contains_int_miss_10000`)**:
  Using `~10×` less memory (`16 KiB`), `SplitBlockBloom` beats
  `@flat_map.FlatHashSet` by **2.14×** on `wasm` (`45.85 µs`), **1.84×** on
  `native` (`21.10 µs`, `2.11 ns`/lookup including full 64-bit `mix64`), and
  **1.79×** on `wasm-gc` (`33.88 µs`).
- **Pre-hashed `UInt64` lookups on `js`**: Because `UInt64` is boxed as a
  JavaScript `BigInt`, prefer `insert_int` / `contains_int` (or `insert` /
  `contains`) over `insert_hash` / `contains_hash` on `js` hot paths to stay
  completely `BigInt`-free.
