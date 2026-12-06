# `ihb2032/tervyx/memscan`

High-throughput `V128` SIMD byte, substring, ASCII, and byte-set scanning with
seamless scalar fallback parity on `js`.

See [docs/packages/memscan.md](../docs/packages/memscan.md) for SIMD strategy
details, Why3/Z3 verification, and 4-backend benchmarks.

## Usage

```mbt check
///|
test {
  assert_eq(@memscan.find_byte(b"hello world", b'w'), Some(6))
  assert_eq(@memscan.find_bytes(b"hello tervyx!", b"tervyx"), Some(6))
  assert_true(@memscan.is_valid_ascii(b"ascii-123"))

  let delims = @memscan.SearchValues(b",;\r\n")
  assert_eq(delims.find_any(b"key=value;next"), Some(9))

  let hits : Array[Int32] = []
  @memscan.find_all_byte_into(b"a,b,c", b',', hits)
  assert_eq(hits, [1, 3])
}
```
