# `ihb2032/tervyx/flat_map`

Flat open-addressed SwissTable hash maps and sets (`FlatHashMap`,
`FlatHashSet`), unboxed integer containers (`IntMap`, `IntSet`), and
contiguous ordered `SortedFlatMap`.

> **Key contract note**: `FlatHashMap` and `FlatHashSet` require consistent
> `Eq` and `Hash` (`a == b` implies `a.hash() == b.hash()`). `SortedFlatMap`
> requires a consistent total order under `Compare`. Floating-point `NaN`
> values violate these invariants and should not be used as keys.

See [docs/packages/flat_map.md](../docs/packages/flat_map.md) for probing
strategies, Why3/Z3 verification, and 4-backend benchmarks.

## How It Works

- **`FlatHashMap` / `FlatHashSet`**: open-addressed SwissTable using 1-byte
  H2 control tags, `7/8` max load (proved by Why3/Z3 to preserve empty probe
  terminators), `V128` 16-byte SIMD probing on `wasm` / `native`, and fused
  H2-tagged linear probing on `wasm-gc` / `js`.
- **`IntMap` / `IntSet`**: primitive-specialized SwissTables storing unboxed
  `Int32` keys directly in `FixedArray[Int32]` without generic `Hash`/`Eq`
  dispatch (`IntSet` drops the value buffer completely for `5` bytes/slot).
- **`SortedFlatMap`**: dual parallel `FixedArray` buffers with Why3/Z3-proved
  `lower_bound` / `upper_bound` / binary search for read-heavy ordered maps.

## Usage

### SwissTable `FlatHashMap` & Atomic `change` / `update`

```mbt check
///|
test {
  let dict = @flat_map.FlatHashMap([("a", 1), ("b", 2)])
  assert_eq(dict.set("b", 20), Some(2))
  dict.change("a", prev => Some(prev.unwrap_or(0) + 10))
  dict.change("b", _ => None)
  debug_inspect(dict.get("a"), content="Some(11)")
  debug_inspect(dict.get("b"), content="None")
}
```

### Unboxed Integer Map (`IntMap`), Set (`IntSet`), & Set Algebra (`FlatHashSet`)

```mbt check
///|
test {
  let counts = @flat_map.IntMap([(1, 10), (2, 20)])
  counts.update(1, prev => prev.unwrap_or(0) + 5)
  assert_eq(counts.get(1), Some(15))

  let ids1 = @flat_map.IntSet([1, 2, 3])
  let ids2 = @flat_map.IntSet([2, 3, 4])
  assert_eq(ids1.intersection(ids2), IntSet([2, 3]))
  assert_true(ids1.difference(ids2).contains(1))

  let s1 = @flat_map.FlatHashSet([1, 2, 3])
  let s2 = @flat_map.FlatHashSet([2, 3, 4])
  assert_eq(s1.intersection(s2).length(), 2)
  assert_true(s1.difference(s2).contains(1))
}
```

### Contiguous Ordered Map (`SortedFlatMap`)

```mbt check
///|
test {
  let sorted = @flat_map.SortedFlatMap([(3, "c"), (1, "a"), (2, "b")])
  debug_inspect(sorted.min(), content="Some((1, \"a\"))")
  debug_inspect(sorted.max(), content="Some((3, \"c\"))")
  inspect(sorted.lower_bound(2), content="1")

  let slice : Array[(Int32, String)] = []
  sorted.range_into(1, 2, slice)
  assert_eq(slice, [(1, "a"), (2, "b")])
}
```
