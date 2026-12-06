# ihb2032/tervyx

Zero-dependency, independently-importable high-performance core extension library
for [MoonBit](https://www.moonbitlang.com/) across `wasm`, `wasm-gc`, `js`, and
`native`, combining battle-tested designs from C++ (Abseil / Folly / LLVM / Boost /
C++23 `std::flat_map`), Rust (`memchr` / `slotmap` / `extract_if`), .NET
(`SearchValues`), OCaml (Jane Street `Core` `change` / `update`), Go
(`Append`-into-dst buffer reuse), Java (Agrona / `fastutil` unboxed `IntMap`),
and MoonBit's native Why3/Z3 formal verification (`moon prove`).

- **API Reference (GitHub Pages)**: <https://ihb2032.github.io/tervyx/>
- **Design & Benchmark Handbook**: [docs/README.md](docs/README.md)
- **Unified API Conventions**: [docs/api_conventions.md](docs/api_conventions.md)

## Packages

Import only the sub-packages you need — the root package adds zero transitive
dependencies:

| Package | Highlights | Design & 4-Backend Benchmarks |
| :--- | :--- | :--- |
| `ihb2032/tervyx/hash` | 64-bit XXH64 (`hash_bytes`, `hash_string`, `mix64`) & streaming `RapidHasher` | [docs/packages/hash.md](docs/packages/hash.md) |
| `ihb2032/tervyx/memscan` | `V128` SIMD `find_byte`, `rfind_byte`, `find_byte2`/`3`, `find_bytes`, `is_valid_ascii`, `.NET`-style `SearchValues` | [docs/packages/memscan.md](docs/packages/memscan.md) |
| `ihb2032/tervyx/small_vec` | Inline `SmallVec4`, `SmallVec8`, fixed-cap `StaticVec`, inline-64-bit `SmallBitSet` | [docs/packages/small_vec.md](docs/packages/small_vec.md) |
| `ihb2032/tervyx/slot_map` | `#valtype Key`, generational `SlotMap`, `DenseSlotMap`, SoA `SecondaryMap` | [docs/packages/slot_map.md](docs/packages/slot_map.md) |
| `ihb2032/tervyx/flat_map` | SIMD SwissTable `FlatHashMap` / `FlatHashSet`, unboxed `IntMap`, contiguous `SortedFlatMap` | [docs/packages/flat_map.md](docs/packages/flat_map.md) |
| `ihb2032/tervyx/btree` | High-fanout cache-friendly `BTreeMap` & `BTreeSet` (single-traversal `change`, `range_into`) | [docs/packages/btree.md](docs/packages/btree.md) |

## Quick Examples

```moonbit nocheck
// SwissTable + OCaml single-lookup atomic `change` + unboxed `IntMap`
let counts = @flat_map.IntMap([(1, 10), (2, 20)])
counts.change(1, fn(cur) { Some(cur.unwrap_or(0) + 5) })

// SIMD byte-set scanning (.NET SearchValues) + Go buffer reuse
let delims = @memscan.SearchValues(b",;\r\n")
let first = delims.find_any(b"key=value;next")
let hits : Array[Int32] = []
@memscan.find_all_byte_into(b"a,b,c", b',', hits)

// ABA-safe generational arena
let entities : @slot_map.SlotMap[String] = @slot_map.SlotMap()
let hero = entities.insert("hero")
ignore(entities.update(hero, fn(name) { name + "!" }))
```

## Formal Verification & Quality Gates

Core algorithmic invariants that fit `moonc-prove 1.0.0-rc1` (SwissTable `7/8`
probe termination and doubling growth, `SmallBitSet` word/bit addressing,
`SlotMap` `Key::null`/`is_null`/`version` contracts, B-Tree INV2 split balance,
and `memscan` inner byte-range verification) are machine-checked by Why3 + Z3
`4.12.6` directly on the owning packages (`memscan`, `small_vec`, `slot_map`,
`flat_map/internal/flat_map_proof`, and `btree/internal/btree_proof`) via
`moon prove` on Linux CI.

Enable the local pre-commit hook:

```sh
git config core.hooksPath .githooks
```

Run the full quality gate locally:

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
