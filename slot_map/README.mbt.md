# `ihb2032/tervyx/slot_map`

Generational arenas (`SlotMap`, `DenseSlotMap`, `SecondaryMap`) with unboxed
`#valtype` `Key` handles, flat Structure-of-Arrays storage, and ABA protection.

See [docs/packages/slot_map.md](../docs/packages/slot_map.md) for SoA memory
layout, Why3/Z3 verification, and 4-backend benchmarks.

## Usage

```mbt check
///|
test {
  let entities : @slot_map.SlotMap[String] = @slot_map.SlotMap()
  let health : @slot_map.SecondaryMap[Int32] = @slot_map.SecondaryMap()

  let hero = entities.insert("hero")
  ignore(health.set(hero, 100))
  assert_eq(entities.get(hero), Some("hero"))
  assert_eq(health.get(hero), Some(100))

  assert_eq(entities.remove(hero), Some("hero"))
  assert_eq(entities.get(hero), None)
}
```
