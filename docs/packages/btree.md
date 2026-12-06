# `ihb2032/tervyx/btree` — Cache-Friendly High-Fanout B-Tree Map & Set

## 1. Purpose, Cross-Language Selection & Tradeoffs

Balanced binary search trees (red-black / AVL trees) allocate one heap node per
key and incur frequent pointer chasing and rotations during sequential builds.
`ihb2032/tervyx/btree` implements a multi-way B-Tree (`@btree.BTreeMap` and
`@btree.BTreeSet`) tailored for compact node allocation, fast bulk construction,
and contiguous range scans:

- **Cross-language design influences**:
  - **C++ (Abseil `btree_map`) & Rust (`std::collections::BTreeMap`)**: Minimum degree `B = 8` (`MIN_KEYS = 7`, `MAX_KEYS = 15`, up to 16 child pointers per internal node), keeping tree height `<= 7` up to 1M keys and cutting node allocations by roughly an order of magnitude compared to binary trees.
  - **OCaml (Jane Street `Core`)**: `@btree.BTreeMap::change` runs a single recursive descent (`Node::change_rec`) that locates, inserts/updates/deletes, and rebalances (split or borrow/merge) in one traversal.
  - **Java (`Arrays.binarySearch`) / C# (`Array.BinarySearch`)**: Internal `Node::search` returns an unboxed `Int32` (`>= 0` found index, `-(slot + 1) < 0` child routing slot) with zero per-level tuple allocation.
  - **Rust (`extract_if`, `retain`, `pop_min`, `pop_max`) & Go (`append_to`, `range_into`)**: Inclusive `[lo, hi]` lazy `range`, zero-intermediate-allocation `range_into`, `O(log n)` endpoint pops, and conditional extraction.
- **Rejected alternatives**:
  - **B+Tree (leaf-linked with duplicated separator keys)**: Requires duplicating keys into internal nodes and maintaining doubly-linked leaf pointers during deletes; storing `(K, V)` directly in internal and leaf nodes (like Rust and Abseil) avoids key duplication and simplifies rebalancing.

## 2. MoonBit Data Layout & Multi-Backend Tradeoffs

- **Node layout**: Each `Node[K, V]` holds three flat `FixedArray` buffers (`keys` of capacity `16`, `vals` of capacity `16`, and `children` of capacity `0` for leaves or `17` for internal nodes) plus a shared `mut len : Int32`. Storing flat `FixedArray` buffers directly inside `Node` eliminates 3 `Array` wrapper heap objects per node and pre-split buffer reallocations; vacated trailing slots are overwritten with live slot `0` on shrink/split so removed references remain GC-eligible. `BTreeMap` tracks rare splits via an in-place `SplitNode` field, avoiding per-call `InsertRes`/`ChangeRes` enum heap allocations during `set` and `change`.
- **Formally verified node binary search & flat cursor iteration**: `Node::search` delegates directly to the Why3/Z3-verified `search_keys(self.keys, self.len, key)` using `keys.unsafe_get(mid)` (proved in-bounds by Z3) and returns an unboxed `Int32`. `BTreeMap::get`, `BTreeMap::min`, `BTreeMap::max`, and `BTreeMap::range` descend directly via `for node = root` loops without allocating `(Bool, Int32)` tuples or `Some(node)` wrappers. `BTreeMap::iter` and `BTreeMap::range` maintain two parallel flat cursor stacks (`nodes : Array[Node[K, V]]`, `idxs : Array[Int32]`) and increment `idxs` in place, eliminating per-element cursor tuple allocation across iteration and bulk exports (`append_to`, `to_array`, `range_into`).
- **Backend tradeoffs**:
  - **Sequential / bulk insertion**: `BTreeMap` outperforms `core/sorted_map` across the 4 backends (**2.08×–8.10×**) due to ~10× fewer heap node allocations, flat `FixedArray` node buffers, and zero red-black rotations.
  - **In-order iteration (`n = 1000`)**: Parallel flat cursor arrays make `BTreeMap::iter2` beat `core/sorted_map` on `native` (**1.34×**), `wasm` (**1.17×**), and `wasm-gc` (**1.05×**).
  - **Random point lookup (`n = 1000`)**: On `wasm`, `BTreeMap` is **1.45× faster** than `core/sorted_map` (`46.58 µs` vs `67.33 µs`). On `wasm-gc`, `js`, and `native`, `core/sorted_map`'s direct binary-tree pointer traversal remains faster at `n = 1000`, whereas `BTreeMap` excels on insertion throughput, lower object count, iteration, single-traversal `change`, and contiguous range queries (`range_into`).

## 3. Structural Invariants, Tests & Formal Verification

`BTreeMap` maintains 4 structural invariants:
- **INV1 (strict order)**: Inside each node, `keys[0] < keys[1] < ... < keys[k - 1]`.
- **INV2 (fill bounds)**: Non-root nodes hold `7 <= keys.length() <= 15`; non-empty roots hold `1 <= keys.length() <= 15`.
- **INV3 (subtree bounds)**: Internal nodes satisfy `children.length() == keys.length() + 1`, with subtree `i` strictly bounded by `(keys[i - 1], keys[i])`.
- **INV4 (uniform leaf depth)**: Leaf nodes sit at uniform depth equal to `height`.

- **Colocated Why3/Z3 formal verification (`btree/node.mbt` + `btree/proof.mbtp`, `proof_enabled = true`)**:
  - `search_keys` (called directly by `Node::search` over `FixedArray[K]` for arbitrary `K : Compare`): Z3 proves loop termination, `unsafe_get` bounds safety, exact hit (`keys[res].compare(key) == 0`), and exact miss routing slot (`0 <= -(res + 1) <= len` with `keys[i] < key` left of slot and `keys[i] > key` right of slot).
  - `btree_split_counts` (called directly by `Node::split_overfull`): Z3 proves splitting an overfull node (`MAX_KEYS + 1 == 16`) around median `MIN_KEYS == 7` produces `(7, 8)` keys, strictly satisfying INV2 (`MIN_KEYS <= count <= MAX_KEYS`) and key conservation (`left + 1 + right == MAX_KEYS + 1`).
- **Whitebox invariant & differential suite**: `btree/btree_wbtest.mbt` recursively verifies INV1–INV4 after insertion, deletion, `pop_min`/`pop_max`, and `change` workloads alongside multi-thousand-step randomized differential tests with 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/btree --target all --release`.

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_btree_insert_seq_1000` | `57.93 µs` | `32.64 µs` | `47.90 µs` | `29.73 µs` |
| `bench_core_sorted_map_insert_seq_1000` | `468.93 µs` | `68.81 µs` | `99.49 µs` | `114.72 µs` |
| `bench_btree_lookup_1000` | `46.58 µs` | `16.10 µs` | `21.77 µs` | `16.82 µs` |
| `bench_core_sorted_map_lookup_1000` | `67.33 µs` | `7.72 µs` | `9.38 µs` | `9.99 µs` |
| `bench_btree_iter_1000` | `38.84 µs` | `7.92 µs` | `11.80 µs` | `10.01 µs` |
| `bench_core_sorted_map_iter_1000` | `45.61 µs` | `8.28 µs` | `9.72 µs` | `13.41 µs` |
| `bench_btree_range_200_of_1000` | `7.38 µs` | `1.72 µs` | `2.39 µs` | `2.00 µs` |

### Takeaways & Guidance

- **Write-heavy / sequential builds**: `BTreeMap` beats `core/sorted_map` across the 4 backends — **`wasm` 8.10×**, **`native` 3.86×**, **`wasm-gc` 2.11×**, **`js` 2.08×**.
- **Ordered iteration & range scans**: `BTreeMap::iter2` beats `core/sorted_map` on **`native` 1.34×**, **`wasm` 1.17×**, and **`wasm-gc` 1.05×**; 200-entry `range` scans finish in `1.72 µs` (`wasm-gc`) and `2.00 µs` (`native`).
- **Wasm lookup**: `BTreeMap` is **1.45×** faster than `core/sorted_map` on `wasm`.
- **Range scans & atomic mutations**: Prefer `BTreeMap` / `BTreeSet` when `range`/`range_into`, `pop_min`/`pop_max`, or single-traversal `change`/`update` matter; for small read-only ordered maps (`<= 256` keys), consider [`SortedFlatMap`](flat_map.md).
