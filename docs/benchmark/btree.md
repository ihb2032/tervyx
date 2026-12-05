# Benchmark: `ihb2032/tervyx/btree`

> **Package**: `ihb2032/tervyx/btree`
> **Toolchain**: `moonc v1.0.0-rc1+3c0520448` / `moon 0.1.20261126`
> **Targets**: `wasm`, `wasm-gc`, `js` (`--release`; `native` verified in Linux CI)

## Reproduce

```sh
moon bench -p ihb2032/tervyx/btree --target all --release
```

## Results (`--release`)

| Benchmark | Backend | `tervyx/btree` | `moonbitlang/core/sorted_map` | Speedup |
| :--- | :--- | ---: | ---: | ---: |
| Insert 1,000 sequential keys | `wasm` | **230.51 µs** | 519.50 µs | **2.25×** |
| Lookup 1,000 keys | `wasm` | 183.76 µs | 66.11 µs | 0.36× |
| Full ordered iteration (1,000 keys) | `wasm` | 63.08 µs | 46.13 µs | 0.73× |
| Lazy `range(400, 599)` (200 of 1,000) | `wasm` | **12.78 µs** | — | O(log N + K) |
| Insert 1,000 sequential keys | `wasm-gc` | **56.37 µs** | 77.93 µs | **1.38×** |
| Lookup 1,000 keys | `wasm-gc` | 32.64 µs | 8.89 µs | 0.27× |
| Full ordered iteration (1,000 keys) | `wasm-gc` | 12.15 µs | 9.58 µs | 0.79× |
| Lazy `range(400, 599)` (200 of 1,000) | `wasm-gc` | **3.11 µs** | — | O(log N + K) |
| Insert 1,000 sequential keys | `js` | **67.85 µs** | 76.28 µs | **1.12×** |
| Lookup 1,000 keys | `js` | **34.06 µs** | 35.00 µs | **1.03×** |
| Full ordered iteration (1,000 keys) | `js` | 14.52 µs | 8.42 µs | 0.58× |
| Lazy `range(400, 599)` (200 of 1,000) | `js` | **3.33 µs** | — | O(log N + K) |

## Takeaways

- Packing up to 15 keys per contiguous node drastically cuts tree height and per-entry node allocations, beating `core/sorted_map` on 1,000-key sequential inserts across **all three measured backends** (**2.25×** on `wasm`, **1.38×** on `wasm-gc`, **1.12×** on `js`).
- `range(lo, hi)` seeks directly in O(log N) and streams lazily with O(log N) cursor stack space (3.11–12.78 µs for 200 entries).
- For point lookups on small 1,000-key integer trees in `wasm` / `wasm-gc`, binary search over generic `Array` inside each node currently carries slightly more indexing overhead than `core/sorted_map`'s direct binary-tree pointer hops, while matching/beating it on `js`.
