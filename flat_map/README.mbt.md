# `ihb2032/tervyx/flat_map`

Flat open-addressed SwissTable hash maps (`FlatHashMap`, `FlatHashSet`),
unboxed integer-keyed `IntMap`, and contiguous ordered `SortedFlatMap`.

See [docs/packages/flat_map.md](../docs/packages/flat_map.md) for probing
strategies, Why3/Z3 verification, and 4-backend benchmarks.

## Usage

```mbt check
///|
test {
  let counts = @flat_map.IntMap([(1, 10), (2, 20)])
  counts.change(1, prev => Some(prev.unwrap_or(0) + 5))
  assert_eq(counts.get(1), Some(15))

  let dict = @flat_map.FlatHashMap([("a", 1), ("b", 2)])
  assert_eq(dict.set("b", 20), Some(2))

  let sorted = @flat_map.SortedFlatMap([(3, "c"), (1, "a"), (2, "b")])
  assert_eq(sorted.get(2), Some("b"))
}
```
