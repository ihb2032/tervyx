# `ihb2032/tervyx/hash` — 64-Bit Non-Cryptographic Hashing (XXH64 + RapidHash Streaming)

## 1. Purpose, Cross-Language Selection & Tradeoffs

MoonBit's standard library provides a 32-bit `Hasher` for general hash tables,
but content fingerprinting, shard routing, Bloom filters, and cross-language
checksums benefit from a 64-bit output space and wide-lane bulk throughput.
`ihb2032/tervyx/hash` provides a standalone 64-bit non-cryptographic hashing
package:

- **Cross-language design influences**:
  - **C / C++ (`xxHash` XXH64)**: 4 independent 64-bit accumulators (32 bytes per stripe for high instruction-level parallelism) paired with zero-copy little-endian `u64le` bitstring loads.
  - **C++ / Rust (`rapidhash` / `wyhash` / `SplitMix64`)**: 128-bit folded multiply mixer `@hash.fold_mul` (XOR of high and low 64-bit halves with zero heap allocation) and `@hash.mix64` finalizer for strong avalanche on short keys and streaming inputs.
  - **Rust (`std::hash::Hasher`)**: Stateful streaming `@hash.RapidHasher` (`write_byte`, `write_bytes`, `write_int`, `write_int64`, `write_uint64`, `write_string`, `finish`) alongside one-shot functions `@hash.hash_bytes`, `@hash.hash_string`, `@hash.hash_int`, `@hash.hash_int64`, and `@hash.hash_uint64` with optional `seed~`.
- **Rejected alternatives**:
  - **SipHash**: Cryptographic HashDoS resistance adds substantial per-block round overhead unnecessary for non-adversarial throughput workloads.
  - **128-bit-multiply bulk main loop**: Emulating `u64 × u64 -> u128` inside a tight bulk loop is slower on Wasm32 and JS than XXH64's 64-bit multiply-rotate lanes.

## 2. MoonBit Data Layout & Multi-Backend Tradeoffs

- **Zero-slice direct-offset loads**: `@hash.hash_bytes` unpacks the underlying `Bytes` buffer and `start_offset` once (`data.data()`, `data.start_offset()`) and advances a raw `Int32` cursor with `Bytes::unsafe_read_uint64_le` / `Bytes::unsafe_read_uint32_le` / `Bytes::unsafe_get`, eliminating per-stripe `BytesView` slicing allocations and repeated offset additions across the 4 targets. `@hash.hash_string` similarly unpacks `StringView::data()` and `start_offset()` once and packs 4 UTF-16 code units per 64-bit lane without UTF-8 transcoding.
- **64-bit arithmetic caveat on `js`**: MoonBit `UInt64` compiles to native 64-bit register ops on `wasm`, `wasm-gc`, and `native`, whereas `js` emulates `UInt64` as two 32-bit halves. On `js`, 64-bit hashing is slower than 32-bit hashing; when targeting `js` for hash-table indexing without 64-bit fingerprint requirements, prefer 32-bit hashing (for example, `flat_map` uses pure 32-bit `fmix32`).

## 3. Invariants & Verification

- **Cross-backend bit determinism**: Identical inputs and seeds produce bit-exact `UInt64` outputs across `wasm`, `wasm-gc`, `js`, and `native`, validated against official XXH64 reference vectors.
- **Length-delimited streaming**: `RapidHasher` mixes chunk lengths to prevent prefix-concatenation ambiguity between `("ab", "c")` and `("a", "bc")`.
- **Test matrix**: Covers 1-bit flip avalanche distribution, seed independence, boundary lengths `0..=64`, and 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/hash --target all --release`.

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_hash_bytes_64_tervyx` | `37.06 ns` | `35.87 ns` | `599.67 ns` | `16.38 ns` |
| `bench_hash_bytes_64_core` | `33.97 ns` | `33.33 ns` | `40.90 ns` | `18.26 ns` |
| `bench_hash_bytes_4096_tervyx` | `262.76 ns` | `1.35 µs` | `19.13 µs` | `237.10 ns` |
| `bench_hash_bytes_4096_core` | `1.36 µs` | `1.64 µs` | `2.10 µs` | `1.32 µs` |
| `bench_hash_string_64_tervyx` | `52.37 ns` | `35.40 ns` | `1.15 µs` | `29.23 ns` |
| `bench_hash_string_64_core` | `92.69 ns` | `85.41 ns` | `81.01 ns` | `77.28 ns` |

### Takeaways & Guidance

- **4096 B buffers**: Direct-offset `unsafe_read_uint64_le` achieves **`237.10 ns`** on `native` (~`17.3 GB/s`, **5.57×** faster than `core` 32-bit `Hasher`), **`262.76 ns`** on `wasm` (~`15.6 GB/s`, **5.18×** faster), and **`1.35 µs`** on `wasm-gc` (**1.21×** faster while producing 64-bit hashes).
- **64-char strings**: **2.64×** faster on `native`, **2.41×** on `wasm-gc`, and **1.77×** on `wasm`.
- **JS target**: Choose 32-bit hashing on JS hot paths unless 64-bit collision resistance or cross-backend XXH64 compatibility is required.
