# `ihb2032/tervyx/small_vec`

Low-allocation inline vectors (`SmallVec4`, `SmallVec8`), fixed-capacity
`StaticVec`, and inline-64-bit `SmallBitSet`.

See [docs/packages/small_vec.md](../docs/packages/small_vec.md) for memory
layout, Why3/Z3 verification, and 4-backend benchmarks.

## Usage

```mbt check
///|
test {
  let v = @small_vec.SmallVec4([1, 2, 3])
  v.push(4)
  assert_true(v.is_inline())
  v.push(5)
  assert_false(v.is_inline())
  assert_eq(v.length(), 5)

  let sv : @small_vec.StaticVec[Int32] = @small_vec.StaticVec(2)
  assert_true(sv.try_push(10))
  assert_true(sv.try_push(20))
  assert_false(sv.try_push(30))

  let bs = @small_vec.SmallBitSet()
  assert_true(bs.insert(3))
  assert_true(bs.insert(42))
  assert_true(bs.is_inline())
  assert_eq(bs.length(), 2)
}
```
