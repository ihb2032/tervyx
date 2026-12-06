# `ihb2032/tervyx/small_vec`

Low-allocation inline vectors (`SmallVec4`, `SmallVec8`), fixed-capacity
`StaticVec`, and inline-64-bit `SmallBitSet`.

See [docs/packages/small_vec.md](../docs/packages/small_vec.md) for memory
layout, Why3/Z3 verification, and 4-backend benchmarks.

## How It Works

- **`SmallVec4` / `SmallVec8`**: store up to 4 or 8 elements directly inside
  the struct without allocating a backing array, spilling to a heap `Array[T]`
  when length exceeds the inline threshold and supporting `shrink_to_inline`.
- **`StaticVec`**: backed by a fixed-length `UninitializedArray[T]` that avoids
  reallocation; `try_push` returns `false` once full.
- **`SmallBitSet`**: stores bits `0..63` inline (a single `UInt64` on `wasm`,
  `wasm-gc`, and `native`; two zero-`BigInt` 32-bit `Int32` halves on `js`)
  and spills transparently when a bit `>= 64` is inserted.

## Usage

### Inline Small Vectors (`SmallVec4` & `SmallVec8`)

```mbt check
///|
test {
  let v = @small_vec.SmallVec4([1, 2, 3])
  v.push(4)
  assert_true(v.is_inline())
  v.push(5)
  assert_false(v.is_inline())
  assert_eq(v.length(), 5)

  assert_eq(v.swap_remove(1), Some(2))
  v.shrink_to_inline()
  assert_true(v.is_inline())

  let buf : Array[Int32] = []
  v.drain_into(buf)
  assert_eq(buf, [1, 5, 3, 4])
  assert_true(v.is_empty())
}
```

### Fixed-Capacity `StaticVec`

```mbt check
///|
test {
  let sv : @small_vec.StaticVec[Int32] = StaticVec(2)
  assert_true(sv.try_push(10))
  assert_true(sv.try_push(20))
  assert_false(sv.try_push(30))
  assert_true(sv.is_full())
  debug_inspect(sv, content="<StaticVec: [10, 20]>")
}
```

### Inline-64-Bit `SmallBitSet`

```mbt check
///|
test {
  let a = @small_vec.SmallBitSet()
  assert_true(a.insert(3))
  assert_true(a.insert(42))
  assert_true(a.is_inline())
  debug_inspect(a.min(), content="Some(3)")
  debug_inspect(a.next_one(4), content="Some(42)")

  let b = @small_vec.SmallBitSet()
  ignore(b.insert(42))
  ignore(b.insert(100))
  a.union_with(b)
  assert_false(a.is_inline())
  assert_eq(a.to_array(), [3, 42, 100])
}
```
