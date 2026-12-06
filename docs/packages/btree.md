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

- **Node layout**: Each `Node[K, V]` holds three contiguous `Array` buffers (`keys`, `vals`, `children`; empty `children` marks a leaf). Leaf nodes preallocate 15 key/value slots; internal nodes also preallocate 16 child slots. Because MoonBit's `Array` is backed by `UninitializedArray`, keys and values carry zero `Option` wrapping.
- **Allocation-free tree descent**: `Node::search` uses `keys.unsafe_get(mid)` inside its bounds-verified binary search and returns an unboxed `Int32`. Both `BTreeMap::get` and `BTreeMap::range` descend directly via `for node = root; ; { ... continue node.children.unsafe_get(idx) }` without allocating `(Bool, Int32)` tuples or `Some(node)` wrappers at each tree level.
- **Backend tradeoffs**:
  - **Sequential / bulk insertion**: `BTreeMap` outperforms `core/sorted_map` across the 4 backends (**1.53×–4.41×**) due to ~10× fewer heap node allocations and zero red-black rotations.
  - **Random point lookup (`n = 1000`)**: On `wasm`, `BTreeMap` is **2.55× faster** than `core/sorted_map` (`26.59 µs` vs `67.70 µs`). On `wasm-gc`, `js`, and `native`, `core/sorted_map`'s direct binary-tree pointer traversal remains ~1.6×–2.2× faster at `n = 1000`, whereas `BTreeMap` excels on insertion throughput, lower object count, single-traversal `change`, and contiguous range queries (`range_into`).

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
| `bench_btree_insert_seq_1000` | `109.16 µs` | `44.16 µs` | `59.62 µs` | `50.20 µs` |
| `bench_core_sorted_map_insert_seq_1000` | `481.82 µs` | `70.80 µs` | `91.06 µs` | `116.97 µs` |
| `bench_btree_lookup_1000` | `26.59 µs` | `17.19 µs` | `20.70 µs` | `17.12 µs` |
| `bench_core_sorted_map_lookup_1000` | `67.70 µs` | `7.67 µs` | `9.85 µs` | `10.41 µs` |
| `bench_btree_iter_1000` | `50.10 µs` | `11.53 µs` | `14.41 µs` | `20.59 µs` |
| `bench_core_sorted_map_iter_1000` | `40.91 µs` | `8.76 µs` | `9.99 µs` | `14.46 µs` |
| `bench_btree_range_200_of_1000` | `11.05 µs` | `2.72 µs` | `2.92 µs` | `4.09 µs` |

### Takeaways & Guidance

- **Write-heavy / sequential builds**: `BTreeMap` beats `core/sorted_map` across the 4 backends — **`wasm` 4.41×**, **`native` 2.33×**, **`wasm-gc` 1.60×**, **`js` 1.53×**.
- **Wasm lookup**: `BTreeMap` is **2.55×** faster than `core/sorted_map` on `wasm`.
- **Range scans & atomic mutations**: Prefer `BTreeMap` / `BTreeSet` when `range`/`range_into`, `pop_min`/`pop_max`, or single-traversal `change`/`update` matter; for small read-only ordered maps (`<= 256` keys), consider [`SortedFlatMap`](flat_map.md).
