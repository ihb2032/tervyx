# Tervyx Benchmarks

Each public sub-package in `ihb2032/tervyx` ships with its own `*_bench_test.mbt`
suite and a dedicated benchmark report in this directory, comparing against
`moonbitlang/core` or straightforward scalar baselines.

## Package Reports

| Package | Report | Highlights |
| :--- | :--- | :--- |
| `ihb2032/tervyx/hash` | [hash.md](hash.md) | 64-bit XXH64 (`u64le` zero-copy) vs `core` 32-bit `Hasher` |
| `ihb2032/tervyx/memscan` | [memscan.md](memscan.md) | `V128` SIMD `find_byte`, `is_valid_ascii`, `SearchValues`, `find_bytes` vs scalar |

## Running All Benchmarks

```sh
moon bench --release
```

To benchmark a single package:

```sh
moon bench -p ihb2032/tervyx/memscan --release
```
