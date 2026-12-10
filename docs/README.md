# Tervyx Design & Benchmark Handbook

`ihb2032/tervyx` is a zero-third-party-dependency, high-performance core
extension library for [MoonBit](https://www.moonbitlang.com/) 1.0. Its public
sub-packages can be imported independently, target `wasm`, `wasm-gc`, `js`, and
`native`, and include colocated Why3/Z3 formal verification (`moon prove`) as a
CI gate.

## Cross-Language Design Atlas

Each sub-package synthesizes proven ideas from systems and functional language
ecosystems, adapted to MoonBit's memory model and 4 compilation targets:

| Source Ecosystem | Adopted Strengths | Packages & Representative APIs |
| :--- | :--- | :--- |
| **C++** (Abseil / Folly / LLVM / Boost / C++23) | SwissTable 16-byte control metadata + `7/8` load factor, high-fanout B-Tree, dual contiguous arrays (`std::flat_map`), inline `SmallVector`, fixed-cap `static_vector`, 4-ary `d_ary_heap` | [`flat_map`](packages/flat_map.md), [`btree`](packages/btree.md), [`small_vec`](packages/small_vec.md), [`heap`](packages/heap.md) |
| **Rust** (`memchr` / `slotmap` / `indexmap` / `dary_heap` / `std`) | SIMD first+last byte substring filtering, 64-bit `#valtype` generational handles (ABA protection) with dense & secondary arenas, Dense SoA + Sparse SwissTable `IndexMap`, hole-based 4-ary `DaryHeap`, `extract_if` conditional removal | [`memscan`](packages/memscan.md), [`slot_map`](packages/slot_map.md), [`index_map`](packages/index_map.md), [`heap`](packages/heap.md), `extract_if` across containers |
| **.NET** (`System.Buffers.SearchValues`) | Precompiled 256-byte lookup table & 4-bit nibble-LUT SIMD byte-set matching | [`memscan`](packages/memscan.md) (`@memscan.SearchValues`) |
| **OCaml** (Jane Street `Core`) | Single-lookup atomic state transitions `change(k, (V?) -> V?)` and `change_priority(k, (P?) -> P?)` | [`flat_map`](packages/flat_map.md), [`btree`](packages/btree.md), [`cache`](packages/cache.md), [`index_map`](packages/index_map.md), [`heap`](packages/heap.md) |
| **Go** (`Append`-into-dst / `unique`) | Caller-buffer reuse without intermediate allocations (`append_to`, `drain_into`, `range_into`, `find_all_byte_into`); canonical `#valtype Symbol` interning handles | Containers, [`memscan`](packages/memscan.md), [`intern`](packages/intern.md) |
| **Java / Linux / SOSP'23 (`kfifo` / `S3-FIFO` / Caffeine / Agrona / `fastutil`)** | Monotonic `head`/`tail` power-of-two circular buffers; 3-queue scan-resistant `S3FifoCache` (zero list mutation on hit, 4-way FIFO Ghost); cache-line-blocked 4-bit W-TinyLFU `TinyLfuSketch`; unboxed `IntMap` & `IntSet`; unboxed `Int32` binary-search encoding (`>= 0` hit, `-(slot + 1)` miss) | [`ring`](packages/ring.md), [`cache`](packages/cache.md) (`@cache.S3FifoCache`, `@cache.TinyLfuSketch`), [`flat_map`](packages/flat_map.md) (`@flat_map.IntMap`, `@flat_map.IntSet`), [`btree`](packages/btree.md) |
| **Columnar / Storage Engines** (Apache Parquet / Arrow / RocksDB / Graf & Lemire `fastfilter` / Rust `xorf`) | Single-cache-line 256-bit `SplitBlockBloom` (Parquet little-endian wire format) & static 3-wise `BinaryFuse8` / `BinaryFuse16` (`~9` / `~18` bits/key) | [`filter`](packages/filter.md) (`@filter.SplitBlockBloom`, `@filter.BinaryFuse8`, `@filter.BinaryFuse16`) |
| **MoonBit 1.0 + Why3/Z3** | `UninitializedArray[T]` zero-`Option` backing storage, `#valtype`, `V128` SIMD layering, colocated `moon prove` contracts | `memscan`, `small_vec`, `slot_map`, `flat_map`, `btree`, `ring`, `cache`, `index_map`, `heap`, `filter`, `intern` |

## Documentation Index

- **Unified API Conventions**: [api_conventions.md](api_conventions.md) — single authoritative vocabulary for container & scanner verbs, trait implementations, and ownership boundaries.
- **Generated HTML API Reference**: <https://ihb2032.github.io/tervyx/> (built by `moon doc` from source docstrings and deployed automatically on pushes to `main`).

## Package Handbooks

Each public package has a single authoritative handbook combining cross-language
design tradeoffs, MoonBit multi-backend data layout, colocated Why3/Z3 formal
verification, and same-machine 4-backend `--release` benchmarks:

| Package | Core Types & Capabilities | Verification | Handbook |
| :--- | :--- | :--- | :--- |
| `ihb2032/tervyx/hash` | `RapidHasher`, 64-bit XXH64 (`hash_bytes`, `hash_string`, `mix64`) | Cross-backend bit-exact vectors | [packages/hash.md](packages/hash.md) |
| `ihb2032/tervyx/memscan` | `V128` byte scanning, `find_bytes`, `is_valid_ascii`, `SearchValues` | `moon prove` (`proof_enabled`) | [packages/memscan.md](packages/memscan.md) |
| `ihb2032/tervyx/small_vec` | `SmallVec4`, `SmallVec8`, `StaticVec`, `SmallBitSet` | `moon prove` (`proof_enabled`) | [packages/small_vec.md](packages/small_vec.md) |
| `ihb2032/tervyx/slot_map` | `#valtype Key`, `SlotMap`, `DenseSlotMap`, `SecondaryMap` | `moon prove` (`proof_enabled`) | [packages/slot_map.md](packages/slot_map.md) |
| `ihb2032/tervyx/flat_map` | `FlatHashMap`, `FlatHashSet`, `IntMap`, `IntSet`, `SortedFlatMap` | `moon prove` (`proof_enabled`) | [packages/flat_map.md](packages/flat_map.md) |
| `ihb2032/tervyx/btree` | `BTreeMap`, `BTreeSet` (min degree 8, 7..15 keys/node) | `moon prove` (`proof_enabled`) | [packages/btree.md](packages/btree.md) |
| `ihb2032/tervyx/ring` | Fixed-cap `RingBuf` & streaming `ByteRing` (monotonic `head`/`tail`, cross-wrap `@memscan`) | `moon prove` (`proof_enabled`) | [packages/ring.md](packages/ring.md) |
| `ihb2032/tervyx/cache` | `S3FifoCache`, `LruCache`, `#valtype CacheStats`, & 4-bit `TinyLfuSketch` | `moon prove` (`proof_enabled`) | [packages/cache.md](packages/cache.md) |
| `ihb2032/tervyx/index_map` | Insertion-ordered `IndexMap` & `IndexSet` (Dense SoA + Sparse SwissTable) | `moon prove` (`proof_enabled`) | [packages/index_map.md](packages/index_map.md) |
| `ihb2032/tervyx/heap` | 4-ary `DaryHeap`, addressable `IndexedHeap`, & streaming `TopK` | `moon prove` (`proof_enabled`) | [packages/heap.md](packages/heap.md) |
| `ihb2032/tervyx/filter` | `FilterKey` trait, Parquet `SplitBlockBloom`, & static `BinaryFuse8` / `BinaryFuse16` | `moon prove` (`proof_enabled`) | [packages/filter.md](packages/filter.md) |
| `ihb2032/tervyx/intern` | `#valtype Symbol`, zero-allocation-on-hit `StringInterner` & `BytesInterner` | `moon prove` (`proof_enabled`) | [packages/intern.md](packages/intern.md) |

> **Scope note on `moonc-prove 1.0.0-rc2`**: Contracts (`where { proof_require / proof_ensure }`) live directly on live production functions in each owning package (`proof_enabled = true` + colocated `proof.mbtp`, zero separate shadow proof sub-packages). Current toolchain boundaries shape what can be contracted directly today:
> 1. Structs with `mut` fields are not yet supported inside contracted functions (`[4207]`).
> 2. Mutable `Array[T]` is not yet modeled in `moonbit_builtin_prelude.mlw`, whereas `FixedArray[T]` is first-class — so `BTreeMap` nodes and `SortedFlatMap` use flat `FixedArray` buffers to verify their generic `K : Compare` binary searches directly.
> 3. `V128` SIMD intrinsics do not yet have a Why3 theory.

## Reproducing Verification & Benchmarks

```sh
# Cross-backend unit tests
moon test --target all

# Why3/Z3 formal verification (requires Z3 4.12.6 on Linux / WSL2)
moon prove

# Line coverage verification
moon test --enable-coverage && moon coverage analyze

# 4-backend release benchmarks
moon bench --target all --release
```
