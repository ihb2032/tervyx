# Benchmark: `ihb2032/tervyx/small_vec`

> **Package**: `ihb2032/tervyx/small_vec`
> **Toolchain**: `moonc v1.0.0-rc1+3c0520448` / `moon 0.1.20261126`
> **Targets**: `wasm`, `wasm-gc`, `js` (`--release`; `native` verified in Linux CI)

## Reproduce

```sh
moon bench -p ihb2032/tervyx/small_vec --target all --release
```

## Results (`--release`)

| Benchmark | Backend | `tervyx/small_vec` | `moonbitlang/core` Baseline | Speedup |
| :--- | :--- | ---: | ---: | ---: |
| `SmallVec4` push 4 inline vs `Array` | `wasm` | **74.16 ns** | 103.32 ns | **1.39×** |
| `SmallVec8` push 8 inline vs `Array` | `wasm` | **88.50 ns** | 117.40 ns | **1.33×** |
| `SmallBitSet` 16 inline ops vs `Map[Int, Unit]` | `wasm` | **85.52 ns** | 1.09 µs | **12.7×** |
| `SmallVec4` push 4 inline vs `Array` | `wasm-gc` | **25.81 ns** | 34.98 ns | **1.36×** |
| `SmallVec8` push 8 inline vs `Array` | `wasm-gc` | **39.25 ns** | 49.02 ns | **1.25×** |
| `SmallBitSet` 16 inline ops vs `Map[Int, Unit]` | `wasm-gc` | **62.47 ns** | 415.97 ns | **6.66×** |
| `SmallVec4` push 4 inline vs `Array` | `js` | **12.95 ns** | 31.73 ns | **2.45×** |
| `SmallVec8` push 8 inline vs `Array` | `js` | **15.55 ns** | 58.14 ns | **3.74×** |
| `SmallBitSet` 16 inline ops vs `Map[Int, Unit]` | `js` | **368.17 ns** | 503.04 ns | **1.37×** |

## Takeaways

- `SmallVec4` and `SmallVec8` eliminate separate backing-buffer allocation and growth reallocations for short sequences (≤ 4 / ≤ 8 items), winning on every measured target — especially on **JS** (**2.45×–3.74×**) where avoiding array-buffer growth saves significant GC churn.
- `SmallBitSet` packs bits `0..63` into a single inline `UInt64`, outperforming `Map[Int, Unit]` by **12.7×** on `wasm` and **6.66×** on `wasm-gc`.
