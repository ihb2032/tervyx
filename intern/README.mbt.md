# `ihb2032/tervyx/intern`

Zero-allocation-on-hit interning pools mapping repeated slices to unboxed 32-bit
`#valtype Symbol` handles:

- **`#valtype Symbol`**: unboxed 32-bit handle (`Symbol::null()` = `0`, live
  indices encoded as `index + 1`) supporting `O(1)` equality, ordering, hashing,
  and direct side-table indexing (`sym.index()`).
- **`StringInterner`**: append-only SwissTable (`7/8` load, zero tombstones)
  paired with dense `String` storage. `intern(view : StringView)` and
  `get(view)` hash and probe directly over UTF-16 code units without allocating
  a `String` on hits, and `resolve(sym)` returns the canonical `String` in
  `O(1)`.
- **`BytesInterner`**: symmetric zero-allocation-on-hit interning pool for
  `BytesView` / `Bytes` using 4-byte-per-step 32-bit hashing (`zero-BigInt` on
  `js`) and `O(1)` `resolve(sym)`.

See [docs/packages/intern.md](../docs/packages/intern.md) for memory layout,
Why3/Z3 formal verification, and 4-backend benchmarks.

## Usage

### Zero-Allocation `StringView` Interning & `O(1)` Symbol Resolution

```mbt check
///|
test {
  let pool = @intern.StringInterner([])
  let src = "let alpha = alpha + beta"
  let s1 = pool.intern(src[4:9])
  let s2 = pool.intern(src[12:17])
  let s3 = pool.intern(src[20:24])

  // Identical slices resolve to the same unboxed 32-bit Symbol.
  assert_eq(s1, s2)
  assert_true(s1 != s3)
  assert_eq(pool.resolve(s1), Some("alpha"))
  assert_eq(pool.resolve(s3), Some("beta"))
  assert_eq(pool.length(), 2)
}
```

### Zero-Allocation `BytesView` Interning

```mbt check
///|
test {
  let pool = @intern.BytesInterner([])
  let frame = b"GET /index HTTP/1.1"
  let m1 = pool.intern(frame[0:3])
  let m2 = pool.intern(b"GET")

  assert_eq(m1, m2)
  assert_eq(pool.resolve(m1), Some(b"GET"))
  assert_eq(pool.length(), 1)
}
```
