# `ihb2032/tervyx/hash`

Fast 64-bit non-cryptographic hashing (**XXH64**, Stafford Mix13 `mix64`,
128-bit `fold_mul`, and streaming **`RapidHasher`**) with bit-exact output
across `wasm`, `wasm-gc`, `js`, and `native`.

> **Security note**: These hash functions are non-cryptographic and are not
> suitable for cryptographic integrity or adversarial HashDoS resistance.

See [docs/packages/hash.md](../docs/packages/hash.md) for cross-backend design
details and 4-backend benchmarks.

## How It Works

- `hash_bytes` implements reference 64-bit **XXH64** with four-stripe
  accumulation and direct-offset reads: native 64-bit words on `wasm`,
  `wasm-gc`, and `native`, and zero-`BigInt` 32-bit `(lo, hi)` arithmetic on
  `js`.
- `hash_string` hashes UTF-16 code units directly in 64-bit lanes without
  UTF-8 transcoding or heap allocation.
- `RapidHasher` provides incremental streaming hashing where variable-length
  writes (`write_bytes`, `write_string`) mix their lengths so boundary splits
  such as `"ab" + "c"` and `"a" + "bc"` hash distinctly.

## Usage

### One-Shot Byte & String Hashing

```mbt check
///|
test {
  inspect(@hash.hash_bytes(b"", seed=0UL), content="17241709254077376921")
  inspect(@hash.hash_bytes(b"abc", seed=0UL), content="4952883123889572249")

  let text = "hello tervyx"
  assert_eq(@hash.hash_string(text), @hash.hash_string(text[0:12]))
  assert_not_eq(@hash.hash_string("abc"), @hash.hash_string("abd"))
}
```

### Integer Mixing & Primitive Hashing

```mbt check
///|
test {
  assert_eq(@hash.mix64(42UL), @hash.mix64(42UL))
  assert_not_eq(@hash.mix64(1UL), @hash.mix64(2UL))
  inspect(@hash.fold_mul(7UL, 13UL), content="91")

  assert_eq(@hash.hash_int(42), @hash.hash_int(42))
  assert_not_eq(@hash.hash_int(42, seed=1UL), @hash.hash_int(42, seed=2UL))
  assert_not_eq(@hash.hash_int64(-1L), @hash.hash_int64(1L))
  assert_not_eq(@hash.hash_uint64(99UL), @hash.hash_uint64(100UL))
}
```

### Streaming Hashing with `RapidHasher`

```mbt check
///|
test {
  let h1 = @hash.RapidHasher()
  let d1 = h1..write_string("user")..write_int(42)..write_byte(b'!').finish()

  let h2 : @hash.RapidHasher = Default::default()
  let d2 = h2..write_string("user")..write_int(42)..write_byte(b'!').finish()
  assert_eq(d1, d2)

  // Length-delimited writes distinguish boundary splits.
  let a = @hash.RapidHasher()..write_string("ab")..write_string("c").finish()
  let b = @hash.RapidHasher()..write_string("a")..write_string("bc").finish()
  assert_not_eq(a, b)
}
```
