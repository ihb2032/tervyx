# ihb2032/tervyx

Zero-dependency, independently-importable high-performance core extension library
for [MoonBit](https://www.moonbitlang.com/) 1.0 across `wasm`, `wasm-gc`, `js`,
and `native`, combining battle-tested designs from C++ (Abseil / Folly / LLVM /
Boost / C++23 `std::flat_map`), Rust (`memchr` / `slotmap` / `extract_if`), .NET
(`SearchValues`), OCaml (Jane Street `Core` `change` / `update`), Go
(`Append`-into-dst buffer reuse), Java (Agrona / `fastutil` unboxed `IntMap`),
and MoonBit's native Why3/Z3 formal verification (`moon prove`).

- **API Reference (GitHub Pages)**: <https://ihb2032.github.io/tervyx/>
- **Design & Benchmark Handbook**: [docs/README.md](docs/README.md)
- **Unified API Conventions**: [docs/api_conventions.md](docs/api_conventions.md)

## Installation

Add `ihb2032/tervyx` to your MoonBit project:

```sh
moon add ihb2032/tervyx
```

Import individual sub-packages in your `moon.pkg` so downstream builds pay for
the containers and utilities you use, with zero transitive third-party
dependencies:

```moonbit nocheck
import {
  "ihb2032/tervyx/flat_map",
  "ihb2032/tervyx/memscan",
  "ihb2032/tervyx/slot_map",
}
```

## Packages

| Package | Highlights | Design & 4-Backend Benchmarks |
| :--- | :--- | :--- |
| `ihb2032/tervyx/hash` | 64-bit XXH64 (`hash_bytes`, `hash_string`, `mix64`) & streaming `RapidHasher` | [docs/packages/hash.md](docs/packages/hash.md) |
| `ihb2032/tervyx/memscan` | 32-byte unrolled `V128` SIMD `find_byte`, `rfind_byte`, `find_byte2`/`3`, `find_bytes`, `is_valid_ascii`, multi-strategy `SearchValues` | [docs/packages/memscan.md](docs/packages/memscan.md) |
| `ihb2032/tervyx/small_vec` | Inline `SmallVec4`, `SmallVec8`, fixed-cap `StaticVec`, inline-64-bit `SmallBitSet` | [docs/packages/small_vec.md](docs/packages/small_vec.md) |
| `ihb2032/tervyx/slot_map` | `#valtype Key`, flat SoA generational `SlotMap`, `DenseSlotMap`, `SecondaryMap` | [docs/packages/slot_map.md](docs/packages/slot_map.md) |
| `ihb2032/tervyx/flat_map` | Single-probe SwissTable `FlatHashMap` / `FlatHashSet`, unboxed `IntMap` / `IntSet`, contiguous `SortedFlatMap` | [docs/packages/flat_map.md](docs/packages/flat_map.md) |
| `ihb2032/tervyx/btree` | High-fanout cache-friendly `BTreeMap` & `BTreeSet` (single-traversal `change`, flat-cursor `iter`/`range`, `range_into`) | [docs/packages/btree.md](docs/packages/btree.md) |
| `ihb2032/tervyx/ring` | Fixed-capacity monotonic `head`/`tail` `RingBuf` & streaming `ByteRing` (two-segment blits, cross-wrap `@memscan` `read_until` framing) | [docs/packages/ring.md](docs/packages/ring.md) |
| `ihb2032/tervyx/cache` | Scan-resistant `S3FifoCache` (SOSP'23, 4-way FIFO Ghost, zero list mutation on hit), flat SoA `LruCache`, `#valtype CacheStats`, & 4-bit W-TinyLFU `TinyLfuSketch` | [docs/packages/cache.md](docs/packages/cache.md) |
| `ihb2032/tervyx/index_map` | Insertion-ordered Dense SoA + Sparse SwissTable `IndexMap` & `IndexSet` (`O(1)` `get_index` / `swap_remove` / `pop`, `shift_remove`, stable `sort_keys` / `sort`, cached-hash set algebra) | [docs/packages/index_map.md](docs/packages/index_map.md) |
| `ihb2032/tervyx/heap` | Flat 4-ary min-heap `DaryHeap`, addressable `IndexedHeap` (`O(log n)` `decrease_priority` / `change_priority` / `remove`), & zero-allocation streaming `TopK` | [docs/packages/heap.md](docs/packages/heap.md) |
| `ihb2032/tervyx/filter` | Apache Parquet-compatible 256-bit `SplitBlockBloom` & static 3-wise `BinaryFuse8` / `BinaryFuse16` (`~9` / `~18` bits/key, zero-`BigInt` `js` integer lookups) | [docs/packages/filter.md](docs/packages/filter.md) |
| `ihb2032/tervyx/intern` | Unboxed `#valtype Symbol` & zero-allocation-on-hit `StringInterner` / `BytesInterner` (append-only SwissTable `V128`/scalar, zero-`BigInt` slice hashing, `O(1)` `resolve`) | [docs/packages/intern.md](docs/packages/intern.md) |

## Quick Examples

```moonbit nocheck
// SwissTable + OCaml single-lookup atomic `change` + unboxed `IntMap`
let counts = @flat_map.IntMap([(1, 10), (2, 20)])
counts.change(1, cur => Some(cur.unwrap_or(0) + 5))

// Multi-strategy SIMD byte-set scanning (.NET SearchValues) + Go buffer reuse
let delims = @memscan.SearchValues(b",;\r\n")
let first = delims.find_any(b"key=value;next")
let hits : Array[Int32] = []
@memscan.find_all_byte_into(b"a,b,c", b',', hits)

// ABA-safe generational arena
let entities : @slot_map.SlotMap[String] = SlotMap()
let hero = entities.insert("hero")
ignore(entities.update(hero, name => name + "!"))
```

## 4-Backend Performance Highlights

Measured in `--release` mode on an **AMD Ryzen 7 7840HS** (WSL2, MoonBit
`v1.0.0-rc1+3c0520448`; see [docs/README.md](docs/README.md) and each package
handbook for complete cross-backend tables):

- **`memscan` (4096 B)**: `is_valid_ascii` reaches `94.32 ns` on `native` (~`43.4 GB/s`, **9.6×** vs scalar) and `959.55 ns` on `wasm-gc` (**2.11×**); `find_byte` reaches `106.64 ns` on `native` (~`38.4 GB/s`, **8.4×**), `144.30 ns` on `wasm` (**11.8×**), `1.10 µs` on `wasm-gc` (**1.58×**), and `1.19 µs` on `js` (**1.57×**); `find_bytes` runs in `211.57 ns` on `native`, `1.30 µs` on `wasm-gc`, and `1.20 µs` on `js`.
- **`hash` (4096 B)**: Direct-offset XXH64 reaches `255.85 ns` on `wasm` (~`16.0 GB/s`, **5.28×** vs `core` 32-bit `Hasher`), `312.57 ns` on `native` (~`13.1 GB/s`, **4.19×**), `1.40 µs` on `wasm-gc` (**1.18×**), and `4.41 µs` on `js` (**4.34×** faster via zero-`BigInt` 32-bit `(lo, hi)` XXH64).
- **`flat_map`**: Single-probe unboxed `IntMap` beats `core/hashmap` across the 4 targets on both `1000`-key insert (`wasm` **2.94×**, `native` **1.47×**, `wasm-gc` **1.22×**, `js` **1.06×**) and hit (`native` `1.99 µs`, `js` `2.73 µs`, `wasm-gc` `3.15 µs`, `wasm` `5.22 µs`); unboxed `IntSet` (`5` bytes/slot) beats built-in `Set[Int32]` across the 4 targets on `1000`-key insert (**1.30×–4.47×**), hit (**1.22×–2.07×**, `1.95 µs` on `native`, `2.06 µs` on `js`), and `500`-overlap `intersection` (**2.31×–6.04×**, `4.81 µs` on `native`, `5.87 µs` on `wasm`); `SortedFlatMap` (`n = 128`) beats `core/sorted_map` on `wasm` (**1.73×**) and `native` (**1.27×**).
- **`btree`**: `BTreeMap` sequential `1000`-key build beats `core/sorted_map` across the 4 targets (**2.11×–8.49×**), borrowed tail-recursive lookup reaches `17.78 µs` on `wasm` (**3.29×** vs `core/sorted_map`) and `9.62 µs` on `wasm-gc`, and flat-cursor iteration beats `core/sorted_map` on `native` (**1.39×**), `wasm` (**1.09×**), and `wasm-gc` (**1.05×**).
- **`slot_map`**: Flat `FixedArray` SoA `SlotMap::get` beats `core/Map` across the 4 targets (**1.52×–3.46×**, down to `732.22 ns` on `native`), and `DenseSlotMap` fragmented iteration leads by **1.40×–7.18×**.
- **`small_vec`**: Both `SmallVec4` and `SmallVec8` beat `Array` across the 4 targets; `SmallBitSet` inline operations beat `core/Map` by **24.7×** on `js` (`18.63 ns` via zero-`BigInt` 32-bit split), **23.5×** on `native` (`18.14 ns`), **11.2×** on `wasm`, and **7.92×** on `wasm-gc`.
- **`ring`**: Monotonic `head`/`tail` `RingBuf` beats `core/deque` across the 4 targets on sliding-window `push_overwrite` (**1.12×–1.79×**, `1.00 µs` on `native`), bounded `try_push_back` + `pop_front` (**1.14×–5.33×**, `1.00 µs` on `native`), contiguous `each` (**1.18×–9.46×**), and bulk `append_to` (**1.70×–12.43×**, `27.99 ns` on `native`); `ByteRing` beats `core/buffer` on 4 KiB streaming I/O (**1.36×–3.32×**) and scans 4 KiB across wrap boundaries in `106.07 ns` on `native` (**17.0×**) and `149.63 ns` on `wasm` (**34.9×**).
- **`cache`**: Scan-resistant `S3FifoCache` beats `LruCache` on hits (**1.17×–1.70×**, `3.56 µs` on `native`, `5.49 µs` on `wasm-gc`) and `core/Map` LRU simulation by **6.92×–10.88×**; flat SoA `LruCache` beats `core/Map` LRU simulation on hits (**4.07×–9.32×**, `4.28 µs` on `native`) and eviction churn (**3.61×–5.65×**, `14.58 µs` on `wasm-gc`, `15.05 µs` on `native`); cache-line-blocked `TinyLfuSketch` beats `core/Map` frequency updates (**2.57×–6.53×**, `4.90 µs` on `native`) and halves 16,384 four-bit counters in `589.11 ns` on `native` and `1.87 µs` on `js`.
- **`index_map`**: Dense SoA + Sparse SwissTable `IndexMap` beats `core/Map` across the 4 targets on 1,000-key insertion (**1.02×–5.29×**, `5.52 µs` on `native`), dense `each` (**1.02×–4.22×**, `537.48 ns` on `wasm-gc`), and `swap_remove` (**1.08×–3.20×**); `IndexSet` beats built-in `Set` across the 4 targets on dense `each` (**1.24×–3.84×**, `447.71 ns` on `wasm-gc`) and cached-hash `intersection` (**1.26×–4.19×**, `2.58 µs` on `native`).
- **`heap`**: Flat 4-ary `DaryHeap` beats `core/priority_queue` across the 4 targets on Floyd `O(n)` build (**1.34×–16.13×**, `1.12 µs` on `native`), 1,000 `push` + `pop` (**1.27×–6.93×**, `11.37 µs` on `native`), and fused `push_pop` (**3.47×–15.21×**, `940.20 ns` on `native`); addressable `IndexedHeap` beats lazy `core/priority_queue` Dijkstra on `wasm` (**3.53×**), `native` (**2.45×**, `11.52 µs`), and `wasm-gc` (**1.13×**); streaming `TopK` (`k=16`, `n=10,000`) beats `Array::sort` by **51.8×–130.0×** (`3.15 µs` on `native`) and beats bounded `core/priority_queue` (`k=64`) across the 4 targets (**1.97×–4.90×**).
- **`filter`**: Single-cache-line `SplitBlockBloom` (`2 MiB`) beats a classic 7-probe Bloom filter on hits across the 4 targets (**1.13×–6.67×**, `65.05 µs` on `native`, `212.79 µs` on `js`), and rejects 10,000 absent `Int32` keys at ~10× smaller footprint than `@flat_map.FlatHashSet` in `21.10 µs` on `native` (**1.84×**), `33.88 µs` on `wasm-gc` (**1.79×**), and `45.85 µs` on `wasm` (**2.14×**); static `BinaryFuse8` / `BinaryFuse16` build 10,000 keys in `177.44 µs` on `native` and probe in `29.05–31.16 µs`.
- **`intern`**: Zero-allocation-on-hit `StringInterner` beats `core/Map[String, Int32]` across the 4 targets on 1,000 `StringView` hits (**1.14×–3.68×**, `15.91 µs` on `native`) and unique insertions (**1.36×–2.66×**); `BytesInterner` beats `Map[Bytes, Int32]` across the 4 targets on `BytesView` hits (**1.47×–2.48×**, `14.66 µs` on `native`, `37.12 µs` on `js`) and unique insertions (**1.22×–1.79×**).

## Formal Verification & Quality Gates

Core algorithmic invariants that fit `moonc-prove 1.0.0-rc1` (generic
`K : Compare` binary search in `BTreeMap` nodes and `SortedFlatMap`, SwissTable
`7/8` probe termination and doubling growth, `SmallBitSet` word/bit addressing,
`SlotMap` `Key::null`/`is_null`/`version` contracts, B-Tree INV2 split balance,
`RingBuf` & `ByteRing` power-of-two sizing, segment & slice bounds,
`TinyLfuSketch`, `LruCache`, & `S3FifoCache` sizing, 2-bit freq saturation, Ghost bounds, Count-Min `min4`, halving, & probe-distance bounds,
`IndexMap` SwissTable `7/8` load, dense growth, & swap-remove bounds,
`DaryHeap`, `IndexedHeap`, & `TopK` 4-ary parent-child bijection, child-range, Floyd heapify, `<= 50%` hash-index sizing, circular probe-distance, & bounded streaming-length invariants,
`SplitBlockBloom` & `BinaryFuse8`/`BinaryFuse16` power-of-two block sizing, shift bounds, word-index, byte-length, & 3-segment slot bounds,
`intern` `Symbol` bijection & SwissTable `7/8` load invariants,
and `memscan` inner byte-range verification) are machine-checked by Why3 + Z3
`4.12.6` directly inside the owning packages (`memscan`, `small_vec`,
`slot_map`, `flat_map`, `btree`, `ring`, `cache`, `index_map`, `heap`, `filter`, and `intern`, each with `proof_enabled = true` and a
colocated `proof.mbtp`) via `moon prove` on Linux CI (70 proved goals).

Enable the local pre-commit hook:

```sh
git config core.hooksPath .githooks
```

Run the local quality gate:

```sh
moon check --deny-warn
moon fmt --check
moon info
moon prove
moon test --target all
moon coverage analyze
moon bench --target all --release
```

## License

Apache-2.0
