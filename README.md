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

## Benchmarks & Formal Verification

- **4-Backend `--release` Benchmarks**: Every public sub-package ships
  `*_bench_test.mbt` comparing against `moonbitlang/core` or scalar baselines
  across `wasm`, `wasm-gc`, `js`, and `native`. Authoritative per-package
  benchmark tables and layout tradeoffs live in
  [docs/packages/\<pkg\>.md](docs/README.md).
- **Colocated Why3/Z3 Formal Verification**: Core algorithmic invariants across
  11 packages (`memscan`, `small_vec`, `slot_map`, `flat_map`, `btree`, `ring`,
  `cache`, `index_map`, `heap`, `filter`, and `intern`, each with
  `proof_enabled = true` and a colocated `proof.mbtp`) are machine-checked via
  `moon prove` with Why3 + Z3 `4.12.6` on Linux CI. See each package's handbook
  under [docs/README.md](docs/README.md) for its exact proved contracts and
  lemmas.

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
