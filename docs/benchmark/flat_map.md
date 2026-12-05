# Benchmark: `ihb2032/tervyx/flat_map`

> **Package**: `ihb2032/tervyx/flat_map`
> **Toolchain**: `moonc v1.0.0-rc1+3c0520448` / `moon 0.1.20261126`
> **Targets**: `wasm`, `wasm-gc`, `js` (`--release`; `native` verified in Linux CI)

## Reproduce

```sh
moon bench -p ihb2032/tervyx/flat_map --target all --release
```

## Results (`--release`)

| Benchmark | Backend | `tervyx/flat_map` | `moonbitlang/core` Baseline | Speedup |
| :--- | :--- | ---: | ---: | ---: |
| `FlatHashMap` insert 1,000 vs `HashMap` | `wasm` | **14.87 µs** | 33.85 µs | **2.28×** |
| `FlatHashMap` hit 1,000 vs `HashMap` | `wasm` | 9.60 µs | 6.10 µs | 0.64× |
| `FlatHashMap` miss 1,000 vs `HashMap` | `wasm` | **9.29 µs** | 10.56 µs | **1.14×** |
| `SortedFlatMap` get 128 vs `SortedMap` | `wasm` | **2.00 µs** | 2.07 µs | **1.04×** |
| `FlatHashMap` insert 1,000 vs `HashMap` | `wasm-gc` | 42.60 µs | 8.32 µs | 0.20× |
| `FlatHashMap` hit 1,000 vs `HashMap` | `wasm-gc` | 13.92 µs | 3.95 µs | 0.28× |
| `FlatHashMap` miss 1,000 vs `HashMap` | `wasm-gc` | 24.56 µs | 3.54 µs | 0.14× |
| `SortedFlatMap` get 128 vs `SortedMap` | `wasm-gc` | 1.74 µs | 849.04 ns | 0.49× |
| `FlatHashMap` insert 1,000 vs `HashMap` | `js` | 51.18 µs | 10.83 µs | 0.21× |
| `FlatHashMap` hit 1,000 vs `HashMap` | `js` | 15.60 µs | 4.25 µs | 0.27× |
| `FlatHashMap` miss 1,000 vs `HashMap` | `js` | 31.04 µs | 4.53 µs | 0.15× |
| `SortedFlatMap` get 128 vs `SortedMap` | `js` | 1.80 µs | 880.21 ns | 0.49× |

## Takeaways

- On **`wasm`** (linear-memory hardware `V128` SIMD), SwissTable `FlatHashMap` outperforms `core/hashmap` by **2.28×** on 1,000-entry bulk inserts (zero per-entry heap object allocations, 87.5% load factor) and **1.14×** on negative lookups (`miss`), while `SortedFlatMap` beats `core/sorted_map` on 128-key lookups with zero tree-node allocations.
- On **`wasm-gc`** and **`js`**, scanning a 16-byte control group scalarly in two passes (`tag` + `empty`) costs more per probe than `core/hashmap`'s single-slot Robin Hood check; `tervyx/flat_map` currently delivers its biggest advantage on linear-memory `wasm` and `native` targets (and `SortedFlatMap` offers minimal memory footprint and cache-sequential iteration on all targets).
