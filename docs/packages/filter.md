# `ihb2032/tervyx/filter` — Cache-Line & Static Probabilistic Filters (`SplitBlockBloom`, `BinaryFuse8`, `BinaryFuse16`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

LSM-tree SSTables, columnar storage engines (Apache Parquet / Arrow), and
distributed join pushdowns rely on probabilistic set-membership filters to
reject absent keys before touching disk or large hash tables.
`ihb2032/tervyx/filter` ships dynamic `@filter.SplitBlockBloom` alongside
static `@filter.BinaryFuse8` and `@filter.BinaryFuse16` (depending on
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
  - **Graf & Lemire 3-wise Binary Fuse Filters (C++ `fastfilter` / Rust `xorf`)**:
    `BinaryFuse8` and `BinaryFuse16` solve a 3-hypergraph peeling system over
    immutable key sets (`from_keys` via the unified `FilterKey` trait, or
    `from_hashes` for precomputed 64-bit hashes), achieving `~9` bits/key at
    `~0.39%` (`1/256`) FPR for `BinaryFuse8` and `~18` bits/key at `~0.0015%`
    (`1/65,536`) FPR for `BinaryFuse16`, answering queries in 3 array loads and
    2 XORs.
- **Tradeoffs**:
  - Choose **`SplitBlockBloom`** when keys arrive incrementally, when bitwise
    `union_with` / `intersect_with` across shards is needed, or when Apache
    Parquet SBBF wire compatibility is required.
  - Choose **`BinaryFuse8`** / **`BinaryFuse16`** for immutable key sets
    (SSTables, Parquet row-group dictionaries, static allowlists): they beat
    Bloom filters in both memory density (`~9` bits/key at `0.39%` FPR vs
    `~13` bits/key for `SplitBlockBloom` at `1%` FPR) and constant-time 3-load
    lookup predictability, at the cost of offline `O(n)` peeling construction.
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
- **Unified `FilterKey` trait + zero-`BigInt` `js` integer hashing (`filter/filter_key.mbt`, `filter/filter_js.mbt`, `filter/filter_u64.mbt`)**:
  - `pub(open) trait FilterKey` unifies `SplitBlockBloom::{insert, contains}` and
    `BinaryFuse8`/`BinaryFuse16::{from_keys, contains}` across built-in keys
    (`Int32`, `Int64`, `UInt64`, `Bytes`, `BytesView`, `String`, `StringView`)
    and custom user types (which only need to implement `filter_hash`).
  - On `js`, `@hash.hash_int(x)` returns a heap-allocated `BigInt` (`UInt64`).
    `filter/filter_js.mbt` overrides `FilterKey` dispatch for `Int32` using
    pure 32-bit `(lo, hi)` Stafford Mix13 (`Math.imul` + `| 0`), speeding up
    `Int32` lookups by **8.8×** (`1.07 ms` -> `121.89 µs`) while remaining
    bit-for-bit identical to `filter/filter_u64.mbt` on `wasm`, `wasm-gc`,
    and `native`.
- **3-wise Binary Fuse segment alignment & zero-`BigInt` `js` (`filter/binary_fuse.mbt`, `filter/filter_js.mbt`, `filter/filter_u64.mbt`)**:
  - `BinaryFuse8` stores unboxed `FixedArray[Byte]` (`1` byte/slot) and
    `BinaryFuse16` stores unboxed `FixedArray[UInt16]` (`2` bytes/slot).
  - Power-of-two `seg_len` guarantees XORing `h0 + seg_len` and
    `h0 + 2 * seg_len` with Graf & Lemire bit-slices (`(h >> 18) & seg_len_mask`
    via `bfuse_h1_offset`, and `h & seg_len_mask`) keeps `(h0, h1, h2)` in three
    strictly distinct, in-bounds aligned blocks (`b`, `b + 1`, `b + 2`) with
    zero self-loop edges; `from_bytes` validates canonical empty headers.
  - Construction attempts direct `O(n)` peeling first (zero sort overhead for
    unique inputs) and deduplicates once on a first peeling failure before
    retrying deterministic seeds up to 100 times.
  - `filter/filter_js.mbt` stores pre-split `(seed_lo, seed_hi)` and
    computes exact 32-bit `mulhi_u32` (`bfuse_fastrange32`) + double `mix64`
    without allocating JS `BigInt` objects, speeding up `Int32` `contains` on
    `js` by **3×** while matching `filter/filter_u64.mbt` bit-for-bit.

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`filter/filter_common.mbt` + `filter/proof.mbtp`, `proof_enabled = true`, 9 proved goals)**:
  - `sbbf_num_blocks`: iterative power-of-two sizing proving exact
    `sbbf_is_pow2(res)`, `1 <= res <= 2^25`, and `res >= min_blocks`.
  - `sbbf_block_shift`: proves exact `32 - log2(num_blocks)` via `sbbf_pow2_exp`
    (`0` when `num_blocks <= 1`, `1..31` otherwise), preventing undefined or
    wrapped shifts `>= 32`.
  - `sbbf_word_index`: proves `block_idx * 8 + lane` stays strictly within
    `[0, num_blocks * 8)` without signed 32-bit overflow.
  - `sbbf_block_bytes`: proves `num_blocks * 32` stays strictly within
    `[32, 1 GiB]` without signed 32-bit overflow.
  - `bfuse_seg_count_len`: proves `seg_count * seg_len` stays within
    `[seg_len, 2^28]` without overflow.
  - `bfuse_array_len`: proves `seg_count_len + 2 * seg_len` satisfies
    `3 * seg_len <= array_len <= 268,959,744` and `seg_count_len < array_len`.
  - `bfuse_h1_base`, `bfuse_h2_base`, & `lemma bfuse_blocks_distinct`: prove the
    second and third segment base slots `h0 + seg_len` and `h0 + 2 * seg_len`
    stay strictly within `[seg_len, seg_count_len + seg_len)` and
    `[2 * seg_len, seg_count_len + 2 * seg_len)` in three pairwise-distinct
    aligned blocks.
  - Unit tests (`filter/split_block_test.mbt`, `filter/split_block_wbtest.mbt`,
    `filter/binary_fuse_test.mbt`, `filter/binary_fuse_wbtest.mbt`) verify zero
    false negatives on 10,000 keys, empirical FPR bounds (`< 1.5%` for
    `SplitBlockBloom`, `< 0.9%` for `BinaryFuse8`, `< 0.05%` for
    `BinaryFuse16`), automatic duplicate key deduplication, cross-backend
    bit-exact parity, serialization validation, and 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc2+ca74ebe6d`, `moon bench -p ihb2032/tervyx/filter --target all --release`.

`SplitBlockBloom` vs classic 7-probe scalar Bloom filter & `@flat_map.FlatHashSet` (10,000 operations):

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_sbbf_l3_hit_10000_of_1m` (2 MiB, single cache line) | `116.64 µs` | `97.58 µs` | `333.97 µs` | `73.70 µs` |
| `bench_classic_bloom_l3_hit_10000_of_1m` (2 MiB, 7 scattered probes) | `160.34 µs` | `143.45 µs` | `2.73 ms` | `89.31 µs` |
| `bench_sbbf_contains_int_miss_10000` (16 KiB) | `57.05 µs` | `37.40 µs` | `216.94 µs` | `25.26 µs` |
| `bench_flat_hash_set_contains_miss_10000` (~160+ KiB) | `117.59 µs` | `71.20 µs` | `63.71 µs` | `41.31 µs` |
| `bench_sbbf_contains_hash_miss_10000` (pre-hashed) | `35.27 µs` | `34.03 µs` | `576.13 µs` | `24.53 µs` |
| `bench_sbbf_contains_hash_hit_10000` (pre-hashed) | `70.94 µs` | `70.86 µs` | `524.49 µs` | `41.44 µs` |
| `bench_sbbf_insert_hash_10000` (pre-hashed) | `78.69 µs` | `77.03 µs` | `556.89 µs` | `44.45 µs` |

### `BinaryFuse8` & `BinaryFuse16` (`n = 10,000` keys: `12.8 KiB` / `25.6 KiB`, 10,000 ops)

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_bfuse8_build_10000` (3-hypergraph peeling) | `263.12 µs` | `249.93 µs` | `5.70 ms` | `192.83 µs` |
| `bench_bfuse8_contains_hash_miss_10000` | `60.11 µs` | `45.46 µs` | `1.04 ms` | `36.95 µs` |
| `bench_bfuse16_contains_hash_miss_10000` | `57.69 µs` | `44.21 µs` | `1.10 ms` | `34.79 µs` |
| `bench_bfuse8_contains_int_miss_10000` | `87.16 µs` | `59.82 µs` | `341.56 µs` | `48.01 µs` |
| `bench_bfuse8_contains_int_hit_10000` | `79.71 µs` | `75.11 µs` | `364.12 µs` | `46.83 µs` |
| `bench_bfuse16_contains_int_miss_10000` | `90.92 µs` | `58.57 µs` | `345.24 µs` | `45.86 µs` |

### Takeaways & Guidance

- **Out-of-L2 cache locality (`2 MiB` filter, `l3_hit_10000_of_1m`)**:
  `SplitBlockBloom` beats a classic 7-probe scalar Bloom filter across the 4
  targets — **8.17×** on `js` (`333.97 µs` vs `2.73 ms`), **1.47×** on
  `wasm-gc`, **1.37×** on `wasm`, and **1.21×** on `native` (`73.70 µs` vs
  `89.31 µs`).
- **Negative-lookup fast reject vs exact hash set (`contains_int_miss_10000`)**:
  Using `~10×` less memory (`16 KiB`), `SplitBlockBloom` beats
  `@flat_map.FlatHashSet` by **2.06×** on `wasm` (`57.05 µs`), **1.90×** on
  `wasm-gc` (`37.40 µs`), and **1.64×** on `native` (`25.26 µs`, `2.53 ns`/lookup
  including full 64-bit `mix64`).
- **Pre-hashed `UInt64` lookups on `js`**: Because `UInt64` is boxed as a
  JavaScript `BigInt`, prefer `insert` / `contains` with `Int32` keys over
  `insert_hash` / `contains_hash` on `js` hot paths to stay completely
  `BigInt`-free.
- **Static `BinaryFuse8` / `BinaryFuse16` density & throughput**: Builds a
  10,000-key `BinaryFuse8` (`12.8 KiB`, `~10.2` bits/key at `~0.39%` FPR;
  `~9.0` bits/key at `n = 1M`) in `192.83 µs` on `native` (~`51.9M` keys/sec)
  and `263.12 µs` on `wasm` (~`38.0M` keys/sec), while probing pre-hashed keys
  in `34.79–36.95 µs` (`3.5–3.7 ns`/lookup) on `native` and `44.21–45.46 µs` on
  `wasm-gc`. Zero-`BigInt` 32-bit `Int32` `contains` runs **3.04×–3.19×** faster
  than `UInt64` `contains_hash` on `js`.
