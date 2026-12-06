# `ihb2032/tervyx/slot_map`

Generational arenas (`SlotMap`, `DenseSlotMap`, `SecondaryMap`) with unboxed
`#valtype` `Key` handles, flat Structure-of-Arrays (SoA) storage, and ABA
protection.

See [docs/packages/slot_map.md](../docs/packages/slot_map.md) for SoA memory
layout, Why3/Z3 verification, and 4-backend benchmarks.

## How It Works

- **`Key`**: an unboxed `#valtype` `(idx, ver)` handle. Live entries carry an
  odd, non-zero version; removing a slot advances its version to even so stale
  handles fail version checks even after the slot index is reused.
- **`SlotMap`**: flat `FixedArray` `vers` / `next_free` + `UninitializedArray[T]`
  values for direct single-indirection `O(1)` lookup and zero per-slot heap
  objects.
- **`DenseSlotMap`**: packs live keys and values into contiguous arrays via
  swap-remove for cache-friendly `O(n)` iteration without scanning freed holes.
- **`SecondaryMap`**: attaches sparse per-component data to primary `Key`
  handles while validating slot versions on access.

## Usage

### Primary Arena & Secondary Component Map

```mbt check
///|
test {
  let entities : @slot_map.SlotMap[String] = SlotMap()
  let health : @slot_map.SecondaryMap[Int32] = SecondaryMap()

  let hero = entities.insert("hero")
  ignore(health.set(hero, 100))
  assert_true(entities.update(hero, name => name + "!"))
  debug_inspect(entities.get(hero), content="Some(\"hero!\")")
  debug_inspect(health.get(hero), content="Some(100)")

  // Removing invalidates `hero` permanently (ABA-safe).
  debug_inspect(entities.remove(hero), content="Some(\"hero!\")")
  debug_inspect(entities.get(hero), content="None")
}
```

### Contiguous Iteration & Conditional Extraction (`DenseSlotMap`)

```mbt check
///|
test {
  let dsm : @slot_map.DenseSlotMap[Int32] = DenseSlotMap()
  let k1 = dsm.insert(10)
  let k2 = dsm.insert(25)
  let k3 = dsm.insert(40)
  ignore(dsm.remove(k1))

  let removed : Array[(@slot_map.Key, Int32)] = []
  dsm.extract_if((_, v) => v >= 30, removed)
  assert_eq(removed, [(k3, 40)])
  assert_eq(dsm.get(k2), Some(25))
  assert_eq(dsm.values().collect(), [25])
}
```
