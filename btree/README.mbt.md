# `ihb2032/tervyx/btree`

Cache-friendly high-fanout ordered `BTreeMap` and `BTreeSet` (minimum degree 8,
storing 7 to 15 keys per contiguous non-root node) with single-traversal
`change`, flat-cursor `iter` / `range`, and caller-buffer `range_into`.

See [docs/packages/btree.md](../docs/packages/btree.md) for node invariants,
Why3/Z3 verification, and 4-backend benchmarks.

## Usage

```mbt check
///|
test {
  let m = @btree.BTreeMap([(3, "c"), (1, "a"), (2, "b")])
  m.change(2, prev => prev.map(v => v + "!"))
  assert_eq(m.get(2), Some("b!"))
  assert_eq(m.min(), Some((1, "a")))

  let slice : Array[(Int32, String)] = []
  m.range_into(1, 2, slice)
  assert_eq(slice, [(1, "a"), (2, "b!")])
}
```
