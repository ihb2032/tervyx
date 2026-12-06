# `ihb2032/tervyx/hash`

Fast 64-bit non-cryptographic hashing (**XXH64** + streaming **`RapidHasher`**)
with bit-exact cross-backend output across `wasm`, `wasm-gc`, `js`, and
`native`.

See [docs/packages/hash.md](../docs/packages/hash.md) for architecture details
and 4-backend benchmarks.

## Usage

```mbt check
///|
test {
  let h1 = @hash.hash_bytes(b"hello tervyx")
  let h2 = @hash.hash_bytes(b"hello tervyx")
  assert_eq(h1, h2)

  let hs = @hash.hash_string("moonbit")
  assert_not_eq(hs, 0UL)

  let hasher = @hash.RapidHasher()
  let digest = hasher..write_string("user")..write_int(42).finish()
  assert_eq(
    digest,
    @hash.RapidHasher()..write_string("user")..write_int(42).finish(),
  )
}
```
