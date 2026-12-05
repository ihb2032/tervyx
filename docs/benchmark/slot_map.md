# Benchmark: `ihb2032/tervyx/slot_map`

> **Package**: `ihb2032/tervyx/slot_map`
> **Toolchain**: `moonc v1.0.0-rc1+3c0520448` / `moon 0.1.20261126`
> **Targets**: `wasm`, `wasm-gc`, `js` (`--release`; `native` verified in Linux CI)

## Reproduce

```sh
moon bench -p ihb2032/tervyx/slot_map --target all --release
```

## Results (`--release`)

| Benchmark | Backend | `tervyx/slot_map` | `moonbitlang/core` `Map` | Speedup |
| :--- | :--- | ---: | ---: | ---: |
| `SlotMap::get` (1,000 lookups) | `wasm` | **2.68 µs** | 6.54 µs | **2.44×** |
| `DenseSlotMap::values` (50% deleted, 500 live) | `wasm` | **2.08 µs** | 15.05 µs | **7.24×** |
| `SlotMap::values` (50% deleted, 500 live) | `wasm` | **4.49 µs** | 15.05 µs | **3.35×** |
| `SlotMap::get` (1,000 lookups) | `wasm-gc` | **2.25 µs** | 3.94 µs | **1.75×** |
| `DenseSlotMap::values` (50% deleted, 500 live) | `wasm-gc` | **2.00 µs** | 2.85 µs | **1.43×** |
| `SlotMap::values` (50% deleted, 500 live) | `wasm-gc` | **2.54 µs** | 2.85 µs | **1.12×** |
| `SlotMap::get` (1,000 lookups) | `js` | **2.67 µs** | 5.14 µs | **1.93×** |
| `DenseSlotMap::values` (50% deleted, 500 live) | `js` | **1.03 µs** | 2.29 µs | **2.22×** |
| `SlotMap::values` (50% deleted, 500 live) | `js` | 3.79 µs | 2.29 µs | 0.60× |

## Takeaways

- Direct indexed access with an unboxed `#valtype Key` avoids hashing and probing altogether, beating `Map[Int, Int]` by **1.75×–2.44×** across `wasm`, `wasm-gc`, and `js`.
- Under 50% deletion fragmentation, `DenseSlotMap::values` iterates tightly packed contiguous memory with zero skipped holes, achieving **7.24×** speedup on `wasm` and **2.22×** on `js`.
