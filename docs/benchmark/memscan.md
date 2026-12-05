# Benchmark: `ihb2032/tervyx/memscan`

> **Package**: `ihb2032/tervyx/memscan`
> **Toolchain**: `moonc v1.0.0-rc1+3c0520448` / `moon 0.1.20261126`
> **Targets**: `wasm`, `wasm-gc`, `js` (`--release`; `native` verified in Linux CI)

## Reproduce

```sh
moon bench -p ihb2032/tervyx/memscan --target all --release
```

## Results (`--release`, 4096 B worst-case match at end)

| Benchmark | Backend | `tervyx/memscan` | Scalar Loop Baseline | Speedup |
| :--- | :--- | ---: | ---: | ---: |
| `find_byte` (`b'\n'`) | `wasm` | **180.89 ns** | 1.78 µs | **9.84×** |
| `is_valid_ascii` | `wasm` | **190.95 ns** | 1.96 µs | **10.26×** |
| `SearchValues::index_of_any` (`"\\\r\n`) | `wasm` | **400.58 ns** | 3.69 µs | **9.21×** |
| `find_bytes` (`"tervyx"`) | `wasm` | **569.22 ns** | — | ~7.2 GB/s |
| `find_byte` (`b'\n'`) | `wasm-gc` | **1.41 µs** | 2.08 µs | **1.48×** |
| `is_valid_ascii` | `wasm-gc` | **1.42 µs** | 2.08 µs | **1.46×** |
| `SearchValues::index_of_any` (`"\\\r\n`) | `wasm-gc` | **1.56 µs** | 3.51 µs | **2.25×** |
| `find_bytes` (`"tervyx"`) | `wasm-gc` | **3.12 µs** | — | ~1.3 GB/s |
| `find_byte` (`b'\n'`) | `js` | **1.92 µs** | 2.17 µs | **1.13×** |
| `is_valid_ascii` | `js` | **1.79 µs** | 1.81 µs | **1.01×** |
| `SearchValues::index_of_any` (`"\\\r\n`) | `js` | **2.14 µs** | 3.14 µs | **1.47×** |
| `find_bytes` (`"tervyx"`) | `js` | **3.98 µs** | — | ~1.0 GB/s |

## Takeaways

- On **`wasm`**, zero-copy 16-byte `V128` SIMD delivers **9.2×–10.3×** speedup (>21 GB/s for `find_byte` and `is_valid_ascii`, >10 GB/s for `SearchValues`).
- On **`wasm-gc`**, `V128` SIMD delivers **1.46×–2.25×** speedup over tight scalar loops.
- On **`js`**, target-specific compilation (`memscan/memscan_js.mbt`) avoids emulated `V128` overhead completely (which was 36×–495× slower), using tight scalar loops and a 256-byte direct table lookup that beats 4-branch delimiter scanning by **1.47×**.
