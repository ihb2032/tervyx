# `ihb2032/tervyx/btree`

Cache-friendly high-fanout ordered `BTreeMap` and `BTreeSet` (minimum degree 8,
storing 7 to 15 keys per contiguous non-root node) with single-traversal
`change`, flat-cursor `iter` / `range`, and caller-buffer `range_into`.

> **Key contract note**: Keys and elements must define a consistent total order
> under `Compare`. Floating-point `NaN` values violate total ordering and should
> not be used as keys.

See [docs/packages/btree.md](../docs/packages/btree.md) for node invariants,
Why3/Z3 verification, and 4-backend benchmarks.

## How It Works

- Each non-root node stores 7 to 15 keys in fixed contiguous `FixedArray`
  buffers, cutting tree depth and pointer chasing relative to binary search
  trees.
- Intra-node search uses a loop-free, division-free 4-step radix-2 binary
  search formally verified by Why3/Z3 alongside B-Tree node split counts.
- `iter` and `range` maintain flat parallel cursor arrays of `O(log n)` depth
  without per-element tuple framing.

## Usage

### Ordered Map & Single-Traversal `change` / `update`

```mbt check
///|
test {
  let m = @btree.BTreeMap([(3, "c"), (1, "a"), (2, "b")])
  m.change(2, prev => prev.map(v => v + "!"))
  m.update(4, prev => prev.unwrap_or("d"))
  debug_inspect(m.get(2), content="Some(\"b!\")")
  debug_inspect(m.min(), content="Some((1, \"a\"))")
  debug_inspect(m.pop_max(), content="Some((4, \"d\"))")
}
```

### Range Queries & Conditional Extraction

```mbt check
///|
test {
  let m = @btree.BTreeMap([(10, "a"), (20, "b"), (30, "c"), (40, "d")])
  let slice : Array[(Int32, String)] = []
  m.range_into(15, 35, slice)
  assert_eq(slice, [(20, "b"), (30, "c")])

  let removed : Array[(Int32, String)] = []
  m.extract_if((k, _) => k >= 30, removed)
  assert_eq(removed, [(30, "c"), (40, "d")])
  assert_eq(m.length(), 2)
}
```

### Ordered Set (`BTreeSet`)

```mbt check
///|
test {
  let a = @btree.BTreeSet([3, 1, 2, 1])
  let b = @btree.BTreeSet([2, 3, 4])
  assert_eq(a.union(b).to_array(), [1, 2, 3, 4])
  assert_eq(a.intersection(b).to_array(), [2, 3])
  assert_eq(a.difference(b).to_array(), [1])
}
```
