# Benchmark: `ihb2032/tervyx/hash`

> **Package**: `ihb2032/tervyx/hash`
> **Toolchain**: `moonc v1.0.0-rc1+3c0520448` / `moon 0.1.20261126`
> **Target**: `wasm` (`--release`)

## Reproduce

```sh
moon bench -p ihb2032/tervyx/hash --release
```

## Results (`wasm --release`)

| Benchmark | `tervyx/hash` (64-bit XXH64) | `moonbitlang/core` (32-bit xxHash32) | Speedup |
| :--- | ---: | ---: | ---: |
| `hash_bytes` (64 B) | 49.70 ns | 36.88 ns | 0.74× (4-stripe setup overhead on 64 B) |
| `hash_bytes` (4096 B) | **764.59 ns** | 1.34 µs | **1.75×** |
| `hash_string` (64 UTF-16 chars) | **55.63 ns** | 94.99 ns | **1.71×** |

## Takeaways

- `hash_bytes` implements the 4-stripe 64-bit **XXH64** algorithm using MoonBit's zero-copy `[u64le(...), ..]` bitstring loads, producing a full 64-bit deterministic digest across `wasm`, `wasm-gc`, `js`, and `native` targets while outperforming `core`'s 32-bit `Bytes::hash` on multi-kilobyte buffers (~5.3 GB/s on Wasm).
- `hash_string` hashes 4 UTF-16 code units per 64-bit lane directly without UTF-8 transcoding or intermediate allocations (**1.71×** faster than `String::hash`).
- For short keys (≤ 64 B), `core`'s 32-bit `Hasher` has lower setup cost; `tervyx/hash` trades a few nanoseconds of setup for a full 64-bit cross-target deterministic digest (`h1`/`h2` splitting for SwissTable, content fingerprints, filters).
