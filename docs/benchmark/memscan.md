# Benchmark: `ihb2032/tervyx/memscan`

> **Package**: `ihb2032/tervyx/memscan`
> **Toolchain**: `moonc v1.0.0-rc1+3c0520448` / `moon 0.1.20261126`
> **Target**: `wasm` (`--release`)

## Reproduce

```sh
moon bench -p ihb2032/tervyx/memscan --release
```

## Results (`wasm --release`, 4096 B worst-case match at end)

| Benchmark | `tervyx/memscan` (`V128` SIMD) | Scalar Loop Baseline | Speedup | Throughput |
| :--- | ---: | ---: | ---: | ---: |
| `find_byte` (`b'\n'`) | **180.89 ns** | 1.78 µs | **9.84×** | ~22.6 GB/s |
| `is_valid_ascii` | **190.95 ns** | 1.96 µs | **10.26×** | ~21.4 GB/s |
| `SearchValues::index_of_any` (`"\\\r\n`) | **400.58 ns** | 3.69 µs | **9.21×** | ~10.2 GB/s |
| `find_bytes` (`"tervyx"`) | **569.22 ns** | — | — | ~7.2 GB/s |

## Takeaways

- `memscan` loads 16-byte `V128` chunks directly from `BytesView` without copying via `internal/simd_probe`, delivering **9×–10×** speedup over tight `unsafe_get` scalar loops on Wasm SIMD128.
- `SearchValues` compiles any pure ASCII byte set (`0x00..0x7F`) into an exact two-table `i8x16_swizzle` nibble lookup (zero false-positive verification), matching 4+ delimiters in parallel at >10 GB/s.
- For buffers shorter than 16 bytes, every function falls back directly to scalar scanning with zero SIMD setup cost.
