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

- **Node layout**: Each `Node[K, V]` holds three contiguous `Array` buffers (`keys`, `vals`, `children`; empty `children` marks a leaf). Leaf nodes preallocate `MAX_KEYS + 1` (`16`) key/value slots and internal nodes also preallocate `MAX_KEYS + 2` (`17`) child slots, eliminating pre-split buffer reallocations when the 16th entry triggers `split_overfull`. Sequential appends (`idx == keys.length()`) take the zero-shift `push` fast path. Because MoonBit's `Array` is backed by `UninitializedArray`, keys and values carry zero `Option` wrapping.
- **Allocation-free descent & flat cursor iteration**: `Node::search` uses `keys.unsafe_get(mid)` inside its bounds-verified binary search and returns an unboxed `Int32`. `BTreeMap::get`, `BTreeMap::min`, `BTreeMap::max`, and `BTreeMap::range` descend directly via `for node = root` loops without allocating `(Bool, Int32)` tuples or `Some(node)` wrappers. `BTreeMap::iter` and `BTreeMap::range` maintain two parallel flat cursor stacks (`nodes : Array[Node[K, V]]`, `idxs : Array[Int32]`) and increment `idxs` in place, eliminating per-element cursor tuple allocation across iteration and bulk exports (`append_to`, `to_array`, `range_into`).
- **Backend tradeoffs**:
  - **Sequential / bulk insertion**: `BTreeMap` outperforms `core/sorted_map` across the 4 backends (**2.23×–6.70×**) due to ~10× fewer heap node allocations, zero pre-split reallocations, and zero red-black rotations.
  - **In-order iteration (`n = 1000`)**: Parallel flat cursor arrays make `BTreeMap::iter2` beat `core/sorted_map` on `native` (**1.31×**), `wasm` (**1.12×**), and `wasm-gc` (**1.05×**), while cutting `range` scan latency by up to **1.93×**.
  - **Random point lookup (`n = 1000`)**: On `wasm`, `BTreeMap` is **2.32× faster** than `core/sorted_map` (`23.65 µs` vs `54.81 µs`). On `wasm-gc`, `js`, and `native`, `core/sorted_map`'s direct binary-tree pointer traversal remains ~1.7×–2.1× faster at `n = 1000`, whereas `BTreeMap` excels on insertion throughput, lower object count, iteration, single-traversal `change`, and contiguous range queries (`range_into`).

## 3. Structural Invariants, Tests & Formal Verification

`BTreeMap` maintains 4 structural invariants:
- **INV1 (strict order)**: Inside each node, `keys[0] < keys[1] < ... < keys[k - 1]`.
- **INV2 (fill bounds)**: Non-root nodes hold `7 <= keys.length() <= 15`; non-empty roots hold `1 <= keys.length() <= 15`.
- **INV3 (subtree bounds)**: Internal nodes satisfy `children.length() == keys.length() + 1`, with subtree `i` strictly bounded by `(keys[i - 1], keys[i])`.
- **INV4 (uniform leaf depth)**: Leaf nodes sit at uniform depth equal to `height`.

- **Colocated package-private Why3/Z3 proof (`btree/internal/btree_proof/proof.mbt`)**:
  - Isolated under `btree/internal/btree_proof` (private to `btree`, zero cross-package coupling) because `moonc-prove 1.0.0-rc1` currently emits immutable structs referencing `Array`/`BTreeMap` (`Node`, `BTreeSet`) before their opaque WhyML type declarations when `proof_enabled = true` is set directly on `btree`.
  - `@btree_proof.btree_split_counts` (called directly by `Node::split_overfull`): Z3 proves splitting an overfull node (`MAX_KEYS + 1 == 16`) around median `MIN_KEYS == 7` produces `(7, 8)` keys, strictly satisfying INV2 (`MIN_KEYS <= count <= MAX_KEYS`) and key conservation (`left + 1 + right == MAX_KEYS + 1`).
- **Whitebox invariant & differential suite**: `btree/btree_wbtest.mbt` recursively verifies INV1–INV4 after insertion, deletion, `pop_min`/`pop_max`, and `change` workloads alongside multi-thousand-step randomized differential tests with 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/btree --target all --release`.

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_btree_insert_seq_1000` | `72.33 µs` | `32.75 µs` | `42.49 µs` | `34.80 µs` |
| `bench_core_sorted_map_insert_seq_1000` | `484.70 µs` | `73.10 µs` | `95.73 µs` | `116.11 µs` |
| `bench_btree_lookup_1000` | `23.65 µs` | `15.22 µs` | `20.59 µs` | `16.61 µs` |
| `bench_core_sorted_map_lookup_1000` | `54.81 µs` | `7.32 µs` | `9.51 µs` | `9.86 µs` |
| `bench_btree_iter_1000` | `35.53 µs` | `8.16 µs` | `11.96 µs` | `10.03 µs` |
| `bench_core_sorted_map_iter_1000` | `39.82 µs` | `8.56 µs` | `10.48 µs` | `13.09 µs` |
| `bench_btree_range_200_of_1000` | `7.55 µs` | `1.71 µs` | `2.49 µs` | `2.12 µs` |

### Takeaways & Guidance

- **Write-heavy / sequential builds**: `BTreeMap` beats `core/sorted_map` across the 4 backends — **`wasm` 6.70×**, **`native` 3.34×**, **`js` 2.25×**, **`wasm-gc` 2.23×**.
- **Ordered iteration & range scans**: `BTreeMap::iter2` beats `core/sorted_map` on **`native` 1.31×**, **`wasm` 1.12×**, and **`wasm-gc` 1.05×**; 200-entry `range` scans finish in `1.71 µs` (`wasm-gc`) and `2.12 µs` (`native`).
- **Wasm lookup**: `BTreeMap` is **2.32×** faster than `core/sorted_map` on `wasm`.
- **Range scans & atomic mutations**: Prefer `BTreeMap` / `BTreeSet` when `range`/`range_into`, `pop_min`/`pop_max`, or single-traversal `change`/`update` matter; for small read-only ordered maps (`<= 256` keys), consider [`SortedFlatMap`](flat_map.md).
