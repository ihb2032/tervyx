# Tervyx Benchmarks

Each public sub-package in `ihb2032/tervyx` ships with its own `*_bench_test.mbt`
suite and a dedicated benchmark report in this directory, comparing against
`moonbitlang/core` or straightforward scalar baselines across all supported
targets (`wasm`, `wasm-gc`, `js`, `native`).

## Package Reports

| Package | Report | Highlights |
| :--- | :--- | :--- |
| `ihb2032/tervyx/hash` | [hash.md](hash.md) | 64-bit XXH64 (`u64le` zero-copy) vs `core` 32-bit `Hasher` |

## Running All Benchmarks (All Backends)

```sh
moon bench --target all --release
```

To benchmark a single package across all backends:

```sh
moon bench -p ihb2032/tervyx/hash --target all --release
```
