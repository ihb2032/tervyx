# `ihb2032/tervyx/memscan`

High-throughput byte, substring, ASCII, and byte-set scanning powered by 16-byte
`V128` SIMD on `wasm` / `native` and unpacked unrolled loops on `wasm-gc` /
`js`.

See [docs/packages/memscan.md](../docs/packages/memscan.md) for SIMD strategy
details, Why3/Z3 verification, and 4-backend benchmarks.

## How It Works

- **Single & multi-byte search** (`find_byte`, `rfind_byte`, `find_byte2`,
  `find_byte3`, `count_byte`, `find_all_byte_into`): uses 32-byte unrolled
  `V128` SIMD on `wasm` / `native` and 4x/8x unpacked scalar loops on
  `wasm-gc` / `js`.
- **Substring search** (`find_bytes`): filters candidate positions by matching
  first and last bytes in parallel before verifying the interior slice (whose
  interior loop carries a Why3/Z3 formal proof).
- **Precompiled byte sets** (`SearchValues`): selects empty, 1–4 byte
  equality, contiguous `[lo..=hi]` range, or 4-bit nibble-LUT SIMD strategies
  on `wasm` / `native`, and 4x unrolled 256-byte table lookups on `wasm-gc` /
  `js`.

## Usage

### Single & Multi-Byte Search

```mbt check
///|
test {
  debug_inspect(@memscan.find_byte(b"hello world", b'w'), content="Some(6)")
  debug_inspect(@memscan.rfind_byte(b"abracadabra", b'a'), content="Some(10)")
  debug_inspect(
    @memscan.find_byte2(b"key=value\n", b'=', b'\n'),
    content="Some(3)",
  )
  debug_inspect(
    @memscan.find_byte3(b"a,b;c:d", b';', b':', b','),
    content="Some(1)",
  )
  inspect(@memscan.count_byte(b"banana", b'a'), content="3")

  let hits : Array[Int32] = []
  @memscan.find_all_byte_into(b"a,b,c,d", b',', hits)
  assert_eq(hits, [1, 3, 5])
}
```

### Substring Search & ASCII Validation

```mbt check
///|
test {
  debug_inspect(
    @memscan.find_bytes(b"hello tervyx!", b"tervyx"),
    content="Some(6)",
  )
  debug_inspect(@memscan.find_bytes(b"hello", b""), content="Some(0)")

  assert_true(@memscan.is_valid_ascii(b"ascii-123"))
  debug_inspect(@memscan.find_non_ascii(b"hi\x80!"), content="Some(2)")
}
```

### Precompiled Byte Sets (`SearchValues`)

```mbt check
///|
test {
  let delims = @memscan.SearchValues(b",;\r\n")
  assert_true(delims.contains(b';'))
  assert_false(delims.contains(b'a'))
  debug_inspect(delims.find_any(b"key=value;next"), content="Some(9)")
  debug_inspect(delims.find_any_except(b"\r\n,ok"), content="Some(3)")
}
```
