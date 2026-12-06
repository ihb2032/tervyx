// Unpacked unrolled byte scanning backend (`wasm-gc`, `js`).
//
// On `wasm-gc`, `Bytes` is a GC `(array (mut i8))` without linear-memory
// `v128.load`; on `js`, `Bytes` is a `Uint8Array`. Unpacking `BytesView::data()`
// and `start_offset()` once outside each loop and running 4x/8x unrolled loops
// avoids lane-packing overhead on `wasm-gc` and per-byte view arithmetic on `js`.
//
// SAFETY NOTE
// Every `buf.unsafe_get(idx)` is bounded by `[start, end)` derived from the
// owning `BytesView` with explicit stride checks (`8`, `4`, or `1`), and
// `self.table` on `SearchValues` has fixed length 256 covering every `Byte` value.

///|
fn find_byte_impl(haystack : BytesView, needle : Byte) -> Int32? {
  let buf = haystack.data()
  let start = haystack.start_offset()
  let end = start + haystack.length()
  let mut i = start
  while i + 8 <= end {
    if buf.unsafe_get(i) == needle ||
      buf.unsafe_get(i + 1) == needle ||
      buf.unsafe_get(i + 2) == needle ||
      buf.unsafe_get(i + 3) == needle ||
      buf.unsafe_get(i + 4) == needle ||
      buf.unsafe_get(i + 5) == needle ||
      buf.unsafe_get(i + 6) == needle ||
      buf.unsafe_get(i + 7) == needle {
      for j in i..<(i + 8) {
        if buf.unsafe_get(j) == needle {
          return Some(j - start)
        }
      }
    }
    i += 8
  }
  while i < end {
    if buf.unsafe_get(i) == needle {
      return Some(i - start)
    }
    i += 1
  }
  None
}

///|
fn rfind_byte_impl(haystack : BytesView, needle : Byte) -> Int32? {
  let buf = haystack.data()
  let start = haystack.start_offset()
  let mut i = start + haystack.length()
  while i - 4 >= start {
    let base = i - 4
    if buf.unsafe_get(base + 3) == needle ||
      buf.unsafe_get(base + 2) == needle ||
      buf.unsafe_get(base + 1) == needle ||
      buf.unsafe_get(base) == needle {
      for j in i>..base {
        if buf.unsafe_get(j) == needle {
          return Some(j - start)
        }
      }
    }
    i = base
  }
  while i > start {
    i -= 1
    if buf.unsafe_get(i) == needle {
      return Some(i - start)
    }
  }
  None
}

///|
fn find_byte2_impl(haystack : BytesView, b1 : Byte, b2 : Byte) -> Int32? {
  let buf = haystack.data()
  let start = haystack.start_offset()
  let end = start + haystack.length()
  for i in start..<end {
    let c = buf.unsafe_get(i)
    if c == b1 || c == b2 {
      return Some(i - start)
    }
  }
  None
}

///|
fn find_byte3_impl(
  haystack : BytesView,
  b1 : Byte,
  b2 : Byte,
  b3 : Byte,
) -> Int32? {
  let buf = haystack.data()
  let start = haystack.start_offset()
  let end = start + haystack.length()
  for i in start..<end {
    let c = buf.unsafe_get(i)
    if c == b1 || c == b2 || c == b3 {
      return Some(i - start)
    }
  }
  None
}

///|
fn count_byte_impl(haystack : BytesView, needle : Byte) -> Int32 {
  let buf = haystack.data()
  let start = haystack.start_offset()
  let end = start + haystack.length()
  let mut count = 0
  let mut i = start
  while i + 4 <= end {
    if buf.unsafe_get(i) == needle {
      count += 1
    }
    if buf.unsafe_get(i + 1) == needle {
      count += 1
    }
    if buf.unsafe_get(i + 2) == needle {
      count += 1
    }
    if buf.unsafe_get(i + 3) == needle {
      count += 1
    }
    i += 4
  }
  while i < end {
    if buf.unsafe_get(i) == needle {
      count += 1
    }
    i += 1
  }
  count
}

///|
fn find_all_byte_into_impl(
  haystack : BytesView,
  needle : Byte,
  dst : Array[Int32],
) -> Unit {
  let buf = haystack.data()
  let start = haystack.start_offset()
  let end = start + haystack.length()
  for i in start..<end {
    if buf.unsafe_get(i) == needle {
      dst.push(i - start)
    }
  }
}

///|
fn find_non_ascii_impl(data : BytesView) -> Int32? {
  let buf = data.data()
  let start = data.start_offset()
  let end = start + data.length()
  let mut i = start
  while i + 8 <= end {
    let acc = buf.unsafe_get(i).to_int() |
      buf.unsafe_get(i + 1).to_int() |
      buf.unsafe_get(i + 2).to_int() |
      buf.unsafe_get(i + 3).to_int() |
      buf.unsafe_get(i + 4).to_int() |
      buf.unsafe_get(i + 5).to_int() |
      buf.unsafe_get(i + 6).to_int() |
      buf.unsafe_get(i + 7).to_int()
    if (acc & 0x80) != 0 {
      for j in i..<(i + 8) {
        if (buf.unsafe_get(j).to_int() & 0x80) != 0 {
          return Some(j - start)
        }
      }
    }
    i += 8
  }
  while i < end {
    if (buf.unsafe_get(i).to_int() & 0x80) != 0 {
      return Some(i - start)
    }
    i += 1
  }
  None
}

///|
/// Precomputed lookup table for scanning arbitrary byte sets, inspired by
/// .NET `SearchValues<Byte>` and `simdjson` nibble classification.
///
/// Uses SIMD strategy dispatch on `wasm` / `native` (empty fast path, 1–4 byte
/// parallel equality, contiguous range `[lo..=hi]`, or 4-bit nibble-LUT) and
/// 4x unrolled table lookups on `wasm-gc` / `js`.
///
/// # Example
/// ```mbt check
/// test {
///   let delims = @memscan.SearchValues(b"\"\\\r\n")
///   debug_inspect(delims.find_any(b"plain text\nnext"), content="Some(10)")
///   debug_inspect(delims.find_any_except(b"\r\n\"ok"), content="Some(3)")
/// }
/// ```
pub struct SearchValues {
  priv table : FixedArray[Byte]
}

///|
/// Builds a `SearchValues` matcher containing every byte present in `needles`.
pub fn SearchValues::SearchValues(needles : BytesView) -> SearchValues {
  let table = FixedArray::make(256, b'\x00')
  for b in needles {
    table[b.to_int()] = b'\x01'
  }
  { table, }
}

///|
/// Finds the first index in `haystack` matching any byte in this set in `O(n)`
/// time.
pub fn SearchValues::find_any(
  self : SearchValues,
  haystack : BytesView,
) -> Int32? {
  let table = self.table
  let buf = haystack.data()
  let start = haystack.start_offset()
  let end = start + haystack.length()
  let mut i = start
  while i + 4 <= end {
    let hit = table.unsafe_get(buf.unsafe_get(i).to_int()).to_int() |
      table.unsafe_get(buf.unsafe_get(i + 1).to_int()).to_int() |
      table.unsafe_get(buf.unsafe_get(i + 2).to_int()).to_int() |
      table.unsafe_get(buf.unsafe_get(i + 3).to_int()).to_int()
    if hit != 0 {
      for j in i..<(i + 4) {
        if table.unsafe_get(buf.unsafe_get(j).to_int()) != b'\x00' {
          return Some(j - start)
        }
      }
    }
    i += 4
  }
  while i < end {
    if table.unsafe_get(buf.unsafe_get(i).to_int()) != b'\x00' {
      return Some(i - start)
    }
    i += 1
  }
  None
}

///|
/// Finds the first index in `haystack` that does not belong to this set in
/// `O(n)` time.
pub fn SearchValues::find_any_except(
  self : SearchValues,
  haystack : BytesView,
) -> Int32? {
  let table = self.table
  let buf = haystack.data()
  let start = haystack.start_offset()
  let end = start + haystack.length()
  let mut i = start
  while i + 4 <= end {
    let all_in = table.unsafe_get(buf.unsafe_get(i).to_int()).to_int() &
      table.unsafe_get(buf.unsafe_get(i + 1).to_int()).to_int() &
      table.unsafe_get(buf.unsafe_get(i + 2).to_int()).to_int() &
      table.unsafe_get(buf.unsafe_get(i + 3).to_int()).to_int()
    if all_in == 0 {
      for j in i..<(i + 4) {
        if table.unsafe_get(buf.unsafe_get(j).to_int()) == b'\x00' {
          return Some(j - start)
        }
      }
    }
    i += 4
  }
  while i < end {
    if table.unsafe_get(buf.unsafe_get(i).to_int()) == b'\x00' {
      return Some(i - start)
    }
    i += 1
  }
  None
}

///|
fn find_bytes_multi(
  haystack : BytesView,
  needle : BytesView,
  hlen : Int32,
  nlen : Int32,
) -> Int32? {
  let buf = haystack.data()
  let start = haystack.start_offset()
  let first = needle.unsafe_get(0)
  let last = needle.unsafe_get(nlen - 1)
  let last_off = nlen - 1
  let limit = start + hlen - nlen + 1
  let mut i = start
  while i + 8 <= limit {
    if buf.unsafe_get(i) == first ||
      buf.unsafe_get(i + 1) == first ||
      buf.unsafe_get(i + 2) == first ||
      buf.unsafe_get(i + 3) == first ||
      buf.unsafe_get(i + 4) == first ||
      buf.unsafe_get(i + 5) == first ||
      buf.unsafe_get(i + 6) == first ||
      buf.unsafe_get(i + 7) == first {
      for j in i..<(i + 8) {
        if buf.unsafe_get(j) == first &&
          buf.unsafe_get(j + last_off) == last &&
          bytes_match_inner(haystack, j - start, needle, nlen) {
          return Some(j - start)
        }
      }
    }
    i += 8
  }
  while i < limit {
    if buf.unsafe_get(i) == first &&
      buf.unsafe_get(i + last_off) == last &&
      bytes_match_inner(haystack, i - start, needle, nlen) {
      return Some(i - start)
    }
    i += 1
  }
  None
}
