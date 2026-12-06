// ── Single & Multi-Byte Search ────────────────────────────────────────

///|
/// Finds the first index of `needle` in `haystack`, or `None` if absent.
///
/// Runs in `O(n)` time, scanning 32 bytes per step (2x unrolled `V128` SIMD)
/// on `wasm` / `native` and unpacked unrolled loops on `wasm-gc` / `js`.
///
/// # Example
/// ```mbt check
/// test {
///   debug_inspect(@memscan.find_byte(b"hello world", b'w'), content="Some(6)")
///   debug_inspect(@memscan.find_byte(b"hello", b'z'), content="None")
/// }
/// ```
pub fn find_byte(haystack : BytesView, needle : Byte) -> Int32? {
  find_byte_impl(haystack, needle)
}

///|
/// Finds the last index of `needle` in `haystack`, or `None` if absent.
///
/// Runs in `O(n)` time from the end of `haystack`.
///
/// # Example
/// ```mbt check
/// test {
///   debug_inspect(@memscan.rfind_byte(b"abracadabra", b'a'), content="Some(10)")
///   debug_inspect(@memscan.rfind_byte(b"hello", b'z'), content="None")
/// }
/// ```
pub fn rfind_byte(haystack : BytesView, needle : Byte) -> Int32? {
  rfind_byte_impl(haystack, needle)
}

///|
/// Finds the first index of either `b1` or `b2` in `haystack`.
///
/// # Example
/// ```mbt check
/// test {
///   debug_inspect(
///     @memscan.find_byte2(b"key=value\n", b'=', b'\n'),
///     content="Some(3)",
///   )
/// }
/// ```
pub fn find_byte2(haystack : BytesView, b1 : Byte, b2 : Byte) -> Int32? {
  find_byte2_impl(haystack, b1, b2)
}

///|
/// Finds the first index of `b1`, `b2`, or `b3` in `haystack`.
///
/// # Example
/// ```mbt check
/// test {
///   debug_inspect(
///     @memscan.find_byte3(b"a,b;c:d", b';', b':', b','),
///     content="Some(1)",
///   )
/// }
/// ```
pub fn find_byte3(
  haystack : BytesView,
  b1 : Byte,
  b2 : Byte,
  b3 : Byte,
) -> Int32? {
  find_byte3_impl(haystack, b1, b2, b3)
}

///|
/// Counts total occurrences of `needle` in `haystack` in `O(n)` time.
///
/// # Example
/// ```mbt check
/// test {
///   inspect(@memscan.count_byte(b"banana", b'a'), content="3")
/// }
/// ```
pub fn count_byte(haystack : BytesView, needle : Byte) -> Int32 {
  count_byte_impl(haystack, needle)
}

///|
/// Finds every index of `needle` in `haystack` in ascending order and appends
/// them directly into `dst` (Go-style caller-buffer reuse, zero intermediate
/// array allocation).
///
/// Uses 16-byte `V128` SIMD bitmask extraction on `wasm` / `native` and an
/// unpacked scalar loop on `wasm-gc` / `js`.
///
/// # Example
/// ```mbt check
/// test {
///   let out : Array[Int32] = []
///   @memscan.find_all_byte_into(b"a,b,c,d", b',', out)
///   assert_eq(out, [1, 3, 5])
/// }
/// ```
pub fn find_all_byte_into(
  haystack : BytesView,
  needle : Byte,
  dst : Array[Int32],
) -> Unit {
  find_all_byte_into_impl(haystack, needle, dst)
}

// ── ASCII Validation ──────────────────────────────────────────────────

///|
/// Finds the first non-ASCII byte (`>= 0x80`) in `data`, or `None` if every
/// byte is valid 7-bit ASCII.
///
/// # Example
/// ```mbt check
/// test {
///   debug_inspect(@memscan.find_non_ascii(b"ascii"), content="None")
///   debug_inspect(@memscan.find_non_ascii(b"hi\x80!"), content="Some(2)")
/// }
/// ```
pub fn find_non_ascii(data : BytesView) -> Int32? {
  find_non_ascii_impl(data)
}

///|
/// Returns `true` if every byte in `data` is valid 7-bit ASCII (`<= 0x7F`).
///
/// # Example
/// ```mbt check
/// test {
///   assert_true(@memscan.is_valid_ascii(b"hello 123"))
///   assert_false(@memscan.is_valid_ascii(b"hello \xFF"))
/// }
/// ```
pub fn is_valid_ascii(data : BytesView) -> Bool {
  find_non_ascii(data) is None
}

// ── SearchValues Shared Inspection ────────────────────────────────────

///|
/// Returns `true` if `b` belongs to this `SearchValues` set in `O(1)` time.
///
/// # Example
/// ```mbt check
/// test {
///   let sv = @memscan.SearchValues(b"\"\\\r\n")
///   assert_true(sv.contains(b'"'))
///   assert_false(sv.contains(b'a'))
/// }
/// ```
pub fn SearchValues::contains(self : SearchValues, b : Byte) -> Bool {
  self.table.unsafe_get(b.to_int()) != b'\x00'
}

// ── Substring Search ──────────────────────────────────────────────────

///|
fn bytes_match_inner(
  haystack : BytesView,
  pos : Int32,
  needle : BytesView,
  nlen : Int32,
) -> Bool where {
  proof_require: nlen >= 2,
  proof_require: nlen <= needle.length(),
  proof_require: 0 <= pos,
  proof_require: pos + nlen <= haystack.length(),
  proof_ensure: res => bytes_match_inner_ok(haystack, pos, needle, nlen, res),
} {
  let stop = nlen - 1
  for j = 1; j < stop; {
    if haystack[pos + j] != needle[j] {
      break false
    }
    continue j + 1
  } nobreak {
    true
  } where {
    proof_invariant: 1 <= j,
    proof_invariant: j <= stop,
    proof_invariant: ∀ k : Int32,
      1 <= k && k < j → haystack[pos + k] == needle[k],
    proof_yield: res => bytes_match_inner_ok(haystack, pos, needle, nlen, res),
  }
}

///|
/// Finds the first index of `needle` inside `haystack`, or `None` if absent.
///
/// Returns `Some(0)` when `needle` is empty. Uses SIMD first+last byte
/// filtering on `wasm` / `native` and unpacked 4x unrolled scanning on
/// `wasm-gc` / `js`.
///
/// # Example
/// ```mbt check
/// test {
///   debug_inspect(
///     @memscan.find_bytes(b"hello tervyx!", b"tervyx"),
///     content="Some(6)",
///   )
///   debug_inspect(@memscan.find_bytes(b"hello", b""), content="Some(0)")
/// }
/// ```
pub fn find_bytes(haystack : BytesView, needle : BytesView) -> Int32? {
  let hlen = haystack.length()
  let nlen = needle.length()
  guard nlen > 0 else { Some(0) }
  guard nlen <= hlen else { None }
  guard nlen > 1 else { find_byte(haystack, needle.unsafe_get(0)) }
  find_bytes_multi(haystack, needle, hlen, nlen)
}
