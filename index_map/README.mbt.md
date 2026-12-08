# `ihb2032/tervyx/index_map`

Insertion-ordered hash map combining dense contiguous `SoA` entry arrays with a
sparse SwissTable index (`V128` 16-way SIMD probing on `wasm` / `native`,
H2-tagged scalar linear probing on `wasm-gc` / `js`).

Modeled after Rust `indexmap`, Python 3.7+ `dict`, Zig `std.ArrayHashMap`,
Abseil SwissTable, OCaml Jane Street `Core` (`change` / `update`), and Go's
`Append`-into-destination pattern (`append_to` / `drain_into`).

See [docs/packages/index_map.md](../docs/packages/index_map.md) for data
layout, Why3/Z3 formal verification, and 4-backend benchmarks.

## Usage

### Ordered Lookup, Dense Indexing & In-Place Sorting

```mbt check
///|
test {
  let m = @index_map.IndexMap([("b", 2), ("a", 1), ("c", 3)])
  assert_eq(m.get("a"), Some(1))
  assert_eq(m.get_index(0), Some(("b", 2)))
  assert_eq(m.get_index_of("c"), Some(2))

  // Stably sort in place and rebuild the sparse index in O(n) without re-hashing.
  m.sort_keys()
  assert_eq(m.to_array(), [("a", 1), ("b", 2), ("c", 3)])
  assert_eq(m.get_index_of("a"), Some(0))
}
```

### Explicit `swap_remove` (`O(1)`) vs `shift_remove` (`O(n)`) & OCaml `change`

```mbt check
///|
test {
  let m = @index_map.IndexMap([("k0", 0), ("k1", 1), ("k2", 2), ("k3", 3)])
  // O(1) swap-remove moves the last entry ("k3") into index 1.
  assert_eq(m.swap_remove("k1"), Some(1))
  assert_eq(m.to_array(), [("k0", 0), ("k3", 3), ("k2", 2)])

  // O(n) shift-remove preserves relative insertion order.
  assert_eq(m.shift_remove("k0"), Some(0))
  assert_eq(m.to_array(), [("k3", 3), ("k2", 2)])

  // Single-lookup OCaml Core `update` & Go-style `append_to`.
  m.update("k2", cur => cur.unwrap_or(0) + 10)
  let out : Array[(String, Int32)] = []
  m.append_to(out)
  assert_eq(out, [("k3", 3), ("k2", 12)])
}
```
