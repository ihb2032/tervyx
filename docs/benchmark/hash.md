# Benchmark: `ihb2032/tervyx/hash`

> **Package**: `ihb2032/tervyx/hash`
> **Toolchain**: `moonc v1.0.0-rc1+3c0520448` / `moon 0.1.20261126`
> **Targets**: `wasm`, `wasm-gc`, `js` (`--release`; `native` verified in Linux CI)

## Reproduce

```sh
moon bench -p ihb2032/tervyx/hash --target all --release
```

## Results (`--release`)

| Benchmark | Backend | `tervyx/hash` (64-bit XXH64) | `moonbitlang/core` (32-bit xxHash32) | Speedup |
| :--- | :--- | ---: | ---: | ---: |
| `hash_bytes` (64 B) | `wasm` | 49.70 ns | 36.88 ns | 0.74× |
| `hash_bytes` (4096 B) | `wasm` | **764.59 ns** | 1.34 µs | **1.75×** |
| `hash_string` (64 chars) | `wasm` | **55.63 ns** | 94.99 ns | **1.71×** |
| `hash_bytes` (64 B) | `wasm-gc` | 47.93 ns | 38.15 ns | 0.80× |
| `hash_bytes` (4096 B) | `wasm-gc` | 1.85 µs | 1.76 µs | 0.95× |
| `hash_string` (64 chars) | `wasm-gc` | **42.76 ns** | 90.49 ns | **2.12×** |
| `hash_bytes` (64 B) | `js` | 685.72 ns | 45.00 ns | 0.07× (`UInt64` emulation in JS) |
| `hash_bytes` (4096 B) | `js` | 17.70 µs | 2.06 µs | 0.12× (`UInt64` emulation in JS) |
| `hash_string` (64 chars) | `js` | 1.15 µs | 79.17 ns | 0.07× (`UInt64` emulation in JS) |

## Takeaways

- On **`wasm`**, 4-stripe 64-bit **XXH64** with zero-copy `[u64le(...), ..]` loads beats `core`'s 32-bit `Bytes::hash` by **1.75×** on 4 KB buffers (~5.3 GB/s), and `hash_string` is **1.71×** faster (on **`wasm-gc`**, **2.12×** faster).
- On **`js`**, 64-bit `UInt64` arithmetic is emulated via two 32-bit limbs, so `core`'s 32-bit `Hasher` is substantially faster when only a 32-bit hash is needed; use `tervyx/hash` on JS when cross-backend bit-exact 64-bit XXH64 determinism is required.
