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
| **OCaml** (Jane Street `Core`) | Single-lookup atomic state transitions `change(k, (V?) -> V?)`, `update(k, (V?) -> V)`, and `change_priority(k, (P?) -> P?)` | [`flat_map`](packages/flat_map.md), [`btree`](packages/btree.md), [`slot_map`](packages/slot_map.md), [`cache`](packages/cache.md), [`index_map`](packages/index_map.md), [`heap`](packages/heap.md) |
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

| Package | Core Types & Capabilities | Formal Verification (`moon prove`) | Handbook |
| :--- | :--- | :--- | :--- |
| `ihb2032/tervyx/hash` | `RapidHasher`, 64-bit XXH64 (`hash_bytes`, `hash_string`, `mix64`) | Cross-backend bit-exact vectors & avalanche tests | [packages/hash.md](packages/hash.md) |
| `ihb2032/tervyx/memscan` | `V128` byte scanning, `find_bytes`, `is_valid_ascii`, `SearchValues` | Direct contract on `bytes_match_inner` in `memscan/memscan.mbt` | [packages/memscan.md](packages/memscan.md) |
| `ihb2032/tervyx/small_vec` | `SmallVec4`, `SmallVec8`, `StaticVec`, `SmallBitSet` | Direct contracts on `bitset_words_for`, `bitset_addr`, `clamp_nonneg` in `small_vec/small_bitset_common.mbt` | [packages/small_vec.md](packages/small_vec.md) |
| `ihb2032/tervyx/slot_map` | `#valtype Key`, `SlotMap`, `DenseSlotMap`, `SecondaryMap` | Direct contracts on `Key::null`/`is_null`/`version` (`slot_map/key.mbt`) & `clamp_nonneg` | [packages/slot_map.md](packages/slot_map.md) |
| `ihb2032/tervyx/flat_map` | `FlatHashMap`, `FlatHashSet`, `IntMap`, `IntSet`, `SortedFlatMap` | Direct contracts on `max_load_for`, `next_pow2_cap`, `max_cap`, `sorted_lower_bound`, `sorted_upper_bound`, `sorted_search` + `flat_map/proof.mbtp` | [packages/flat_map.md](packages/flat_map.md) |
| `ihb2032/tervyx/btree` | `BTreeMap`, `BTreeSet` (min degree 8, 7..15 keys/node) | Direct contracts on `search_keys` (`K : Compare` binary search) and `btree_split_counts` + `btree/proof.mbtp` | [packages/btree.md](packages/btree.md) |
| `ihb2032/tervyx/ring` | Fixed-cap `RingBuf` & streaming `ByteRing` (monotonic `head`/`tail`, two-segment blits, cross-wrap `@memscan` framing) | Direct contracts on `clamp_ring_cap`, `grow_ring_pow2`, `ring_phys_cap`, `ring_first_len`, `clamp_range_len`, `ring_overwrite_drop` in `ring/ring_common.mbt` + `ring/proof.mbtp` | [packages/ring.md](packages/ring.md) |
| `ihb2032/tervyx/cache` | Scan-resistant `S3FifoCache`, flat SoA `LruCache`, `#valtype CacheStats`, & cache-line-blocked 4-bit `TinyLfuSketch` (zero-`BigInt` `js` paths) | Direct contracts on `TinyLfuSketch` (6), `LruCache` / shared index (4), and `S3FifoCache` partitioning, 2-bit freq saturation, & Ghost sizing (5) in `cache/cache_common.mbt` + `cache/proof.mbtp` | [packages/cache.md](packages/cache.md) |
| `ihb2032/tervyx/index_map` | Insertion-ordered `IndexMap` & `IndexSet` (Dense SoA + Sparse SwissTable, `O(1)` `get_index`/`swap_remove`/`pop`, `shift_remove`, stable `sort_keys`/`sort`, cached-hash set algebra) | Direct contracts on `index_max_load`, `index_grow_pow2`, `index_next_pow2_cap`, `index_dense_next_cap`, `index_swap_back_idx` in `index_map/index_common.mbt` + `index_map/proof.mbtp` | [packages/index_map.md](packages/index_map.md) |
| `ihb2032/tervyx/heap` | Flat 4-ary min-heap `DaryHeap` (Floyd `O(n)` heapify, fused `push_pop` / `replace_top`), addressable `IndexedHeap` (`O(log n)` `decrease_priority` / `change_priority` / `remove`), & zero-allocation streaming `TopK` | Direct contracts on `dary4_parent`, `dary4_first_child`, `dary4_child_end`, `heap_next_cap`, `heap_last_parent`, `grow_heap_index`, `heap_index_cap`, `heap_probe_dist`, `topk_clamp_k`, `topk_next_len` in `heap/heap_common.mbt` + `heap/proof.mbtp` | [packages/heap.md](packages/heap.md) |
| `ihb2032/tervyx/filter` | Dynamic 256-bit `SplitBlockBloom` (Apache Parquet wire format, `union_with` / `intersect_with`) & static 3-wise `BinaryFuse8` / `BinaryFuse16` (`~9` / `~18` bits/key, zero-`BigInt` `js` integer lookups) | Direct contracts on `grow_filter_pow2`, `sbbf_num_blocks`, `sbbf_log2_aux`, `sbbf_block_shift`, `sbbf_word_index`, `sbbf_block_bytes`, `bfuse_seg_count_len`, `bfuse_array_len`, `bfuse_h1_base`, `bfuse_h2_base` in `filter/filter_common.mbt` + `filter/proof.mbtp` | [packages/filter.md](packages/filter.md) |
| `ihb2032/tervyx/intern` | `#valtype Symbol`, zero-allocation-on-hit `StringInterner` & `BytesInterner` (append-only SwissTable `V128`/scalar, zero-`BigInt` 32-bit slice hashing, `O(1)` `resolve`) | Direct contracts on `Symbol::null`/`is_null`/`index`, `symbol_from_index`, `intern_max_load`, `intern_grow_pow2`, `intern_next_pow2_cap` in `intern/symbol.mbt`, `intern/intern_common.mbt` + `intern/proof.mbtp` | [packages/intern.md](packages/intern.md) |

> **Scope note on `moonc-prove 1.0.0-rc1`**: Contracts (`where { proof_require / proof_ensure }`) live directly on live production functions in each owning package (`proof_enabled = true` + colocated `proof.mbtp`, zero separate shadow proof sub-packages). Current toolchain boundaries shape what can be contracted directly today:
> 1. Structs with `mut` fields are not yet supported inside contracted functions (`[4207]`).
> 2. Mutable `Array[T]` is not yet modeled in `moonbit_builtin_prelude.mlw`, whereas `FixedArray[T]` is first-class — so `BTreeMap` nodes and `SortedFlatMap` use flat `FixedArray` buffers to verify their generic `K : Compare` binary searches directly.
> 3. `V128` SIMD intrinsics do not yet have a Why3 theory.

## 4-Backend Benchmark Highlights (WSL2 Local)

Measured sequentially in `--release` mode on an **AMD Ryzen 7 7840HS** (16 CPUs,
`Linux 6.18.58.1-microsoft-standard-WSL2`, MoonBit `v1.0.0-rc1+3c0520448`, full
tables in each package handbook):

- **`memscan` (4096 B)**: `find_byte` runs in `106.64 ns` on `native` (**8.4×** vs scalar `895.58 ns`, ~`38.4 GB/s`), `144.30 ns` on `wasm` (**11.8×**), `1.10 µs` on `wasm-gc` (**1.58×**), and `1.19 µs` on `js` (**1.57×**); `is_valid_ascii` runs in `94.32 ns` on `native` (**9.6×**, ~`43.4 GB/s`) and `959.55 ns` on `wasm-gc` (**2.11×**); `find_bytes` runs in `211.57 ns` on `native`, `1.30 µs` on `wasm-gc` (**3.36×** faster than lane-packed SIMD), and `1.20 µs` on `js` (**2.43×** faster).
- **`hash`**: Direct-offset `hash_bytes(4096 B)` runs in `255.85 ns` on `wasm` (**5.28×** vs `core` 32-bit `Hasher` at `1.35 µs`, ~`16.0 GB/s`), `312.57 ns` on `native` (**4.19×**, ~`13.1 GB/s`), `1.40 µs` on `wasm-gc` (**1.18×**), and `4.41 µs` on `js` (**4.34×** faster via zero-`BigInt` 32-bit `(lo, hi)` XXH64); `hash_string(64)` is **1.85×–2.64×** faster on `wasm`, `wasm-gc`, and `native` and **4.42×** faster on `js` (`259.99 ns`).
- **`small_vec`**: `SmallBitSet` inline operations run in `18.14 ns` on `native` (**23.5×** vs `core/Map`), `18.63 ns` on `js` (**24.7×** vs `core/Map` via zero-`BigInt` 32-bit split, **14.15×** faster than `UInt64`), `45.03 ns` on `wasm-gc` (**7.92×**), and `89.92 ns` on `wasm` (**11.2×**); both `SmallVec4` and `SmallVec8` beat `Array` across `wasm`, `wasm-gc`, `js`, and `native`.
- **`slot_map`**: Flat `FixedArray` SoA `SlotMap::get(1000)` beats `core/Map` across `wasm`, `wasm-gc`, `js`, and `native` (**1.52×–3.46×**, down to `732.22 ns` on `native`); `DenseSlotMap` (**1.40×–7.18×**) and `SlotMap` (**1.08×–5.09×**) fragmented iteration both beat `core/Map` across the 4 targets.
- **`flat_map`**: Single-probe unboxed `IntMap` beats `core/hashmap` on both `1000`-key insert (`wasm` **2.94×**, `native` **1.47×**, `wasm-gc` **1.22×**, `js` **1.06×**) and hit (`js` **1.47×**, `wasm-gc` **1.46×**, `wasm` **1.24×**, `native` **1.23×** at `1.99 µs`) across the 4 targets; unboxed `IntSet` (`5` bytes/slot) beats built-in `Set[Int32]` across the 4 targets on `1000`-key insert (**1.30×–4.47×**, `5.57 µs` on `native`), hit (**1.22×–2.07×**, `1.95 µs` on `native`, `2.06 µs` on `js`), and `500`-overlap `intersection` (**2.31×–6.04×**, `4.64 µs` on `wasm-gc`, `4.81 µs` on `native`, `5.87 µs` on `wasm`); `SortedFlatMap` (`n = 128`) beats `core/sorted_map` on `wasm` (**1.73×**) and `native` (**1.27×**, `651.38 ns`).
- **`btree`**: `BTreeMap` sequential insert (`1000` keys) beats `core/sorted_map` across the 4 targets (**2.11×–8.49×**, down to `20.78 µs` on `wasm-gc` and `30.55 µs` on `native`); borrowed `Node::get_rec` + unrolled radix-2 search reaches `17.78 µs` on `wasm` (**3.29×** vs `core/sorted_map`) and `9.62 µs` on `wasm-gc`; parallel flat-cursor iteration beats `core/sorted_map` on `native` (**1.39×**), `wasm` (**1.09×**), and `wasm-gc` (**1.05×**).
- **`ring`**: Monotonic `head`/`tail` `RingBuf` beats `core/deque` across the 4 targets on sliding-window `push_overwrite` (**1.12×–1.79×**, `1.00 µs` on `native`), bounded `try_push_back` + `pop_front` (**1.14×–5.33×**, `1.00 µs` on `native`), contiguous `each` (**1.18×–9.46×**), and bulk `append_to` (**1.70×–12.43×**, `27.99 ns` on `native`); `ByteRing` beats `core/buffer` on 4 KiB streaming I/O (**1.36×–3.32×**), runs cross-wrap `find_byte` in `106.07 ns` on `native` (**17.0×**) and `149.63 ns` on `wasm` (**34.9×**), and extracts 512 B frames via `read_until_into` in `50.02 ns` on `native`.
- **`cache`**: Scan-resistant `S3FifoCache` performs zero linked-list mutations on hits, beating `LruCache::get` by **1.17×–1.70×** and `core/Map` LRU simulation by **6.92×–10.88×** (`3.56 µs` on `native`, `5.49 µs` on `wasm-gc`, `5.98 µs` on `wasm`, `7.44 µs` on `js`), while 4-way FIFO Ghost handles scan churn in `33.29 µs` on `wasm` (**6.23×**) and `19.10 µs` on `native` (**3.79×**); flat SoA `LruCache` beats `core/Map` LRU simulation on hits (**4.07×–9.32×**, `4.28 µs` on `native`) and eviction churn (**3.61×–5.65×**, `14.58 µs` on `wasm-gc`, `15.05 µs` on `native`); cache-line-blocked `TinyLfuSketch` beats `core/Map` frequency updates (**2.57×–6.53×**, `4.90 µs` on `native`) and halves 16,384 four-bit counters in `589.11 ns` on `native` and `1.87 µs` on `js`.
- **`index_map`**: Dense SoA + Sparse SwissTable `IndexMap` beats `core/Map` across the 4 targets on 1,000-key insertion (**1.02×–5.29×**, `5.52 µs` on `native`, `7.23 µs` on `wasm`), dense `each` iteration (**1.02×–4.22×**, `537.48 ns` on `wasm-gc`), and 500-key `swap_remove` (**1.08×–3.20×**, `9.30 µs` on `native`); `IndexSet` beats built-in `Set` across the 4 targets on dense `each` (**1.24×–3.84×**, `447.71 ns` on `wasm-gc`, `963.88 ns` on `js`) and cached-hash `intersection` (**1.26×–4.19×**, `2.58 µs` on `native`, `3.88 µs` on `wasm`).
- **`heap`**: Flat 4-ary `DaryHeap` beats `core/priority_queue` across the 4 targets on Floyd `O(n)` 1,000-element build (**1.34×–16.13×**, `1.12 µs` on `native`, `1.93 µs` on `wasm`), 1,000 `push` + `pop` (**1.27×–6.93×**, `11.37 µs` on `native`, `14.03 µs` on `wasm`), and fused `push_pop` (**3.47×–15.21×**, `940.20 ns` on `native`, `1.68 µs` on `js`); addressable `IndexedHeap` beats lazy `core/priority_queue` Dijkstra on `wasm` (**3.53×**, `21.00 µs`), `native` (**2.45×**, `11.52 µs`), and `wasm-gc` (**1.13×**, `12.65 µs`); streaming `TopK` (`k=16`, `n=10,000`) beats `Array::sort` by **51.8×–130.0×** (`3.15 µs` on `native`, `5.24 µs` on `wasm`) and beats bounded `core/priority_queue` (`k=64`) across the 4 targets (**1.97×–4.90×**).
- **`filter`**: Single-cache-line `SplitBlockBloom` (`2 MiB`) beats a classic 7-probe scalar Bloom filter on hits across the 4 targets (**1.13×–6.67×**, `65.05 µs` on `native`, `85.61 µs` on `wasm-gc`, `104.19 µs` on `wasm`, `212.79 µs` on `js` via zero-`BigInt` 32-bit `mix64`), and rejects 10,000 absent `Int32` keys in `21.10 µs` on `native` (**1.84×** vs `@flat_map.FlatHashSet` at ~10× smaller footprint), `33.88 µs` on `wasm-gc` (**1.79×**), and `45.85 µs` on `wasm` (**2.14×**); static `BinaryFuse8` / `BinaryFuse16` build 10,000 keys in `177.44 µs` on `native` (`199.22 µs` on `wasm`) and answer 10,000 pre-hashed queries in `29.05–31.16 µs` on `native` (`40.75–41.78 µs` on `wasm-gc`).
- **`intern`**: Zero-allocation-on-hit `StringInterner` beats `core/Map[String, Int32]` across the 4 targets on 1,000 `StringView` interning hits (**1.14×–3.68×**, `15.91 µs` on `native`, `30.92 µs` on `wasm`, `32.35 µs` on `wasm-gc`, `64.28 µs` on `js`) and 1,000 unique insertions (**1.36×–2.66×**, `22.93 µs` on `native`, `42.71 µs` on `js`); `BytesInterner` beats `Map[Bytes, Int32]` across the 4 targets on both `BytesView` hits (**1.47×–2.48×**, `14.66 µs` on `native`, `37.12 µs` on `js`) and unique insertions (**1.22×–1.79×**).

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
