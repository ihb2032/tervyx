// SAFETY NOTE
// `buf` is a `FixedArray[Byte]` of length `phys_cap`, where `phys_cap` is
// either `0` (when `max_cap == 0`, with `mask == 0`, `head == 0`, `tail == 0`)
// or the smallest power of two `>= max_cap` (with `mask == phys_cap - 1`,
// `0 <= tail - head <= max_cap <= phys_cap <= 2^29` in 32-bit two's-complement
// arithmetic). Because `mask = 2^k - 1` clears the sign bit, `(idx & mask)`
// lies strictly in `[0, phys_cap)` for every `Int32`.
// Every contiguous bulk copy (`blit_from_bytes`, `FixedArray::unsafe_blit`,
// `Array::unsafe_blit_fixed`) and temporary `@memscan` scan uses lengths
// bounded by the formally proved `ring_first_len` and `clamp_range_len`.
// `fixed_as_bytes` (`%identity`) is used only in two strictly safe ways:
// (1) transiently inside read-only scan helpers whose `BytesView` never escapes
// the function before any mutation, and (2) on freshly allocated, unshared
// `FixedArray[Byte]` results returned as owned `Bytes` (`read_bytes`,
// `read_until`, `to_bytes`).

///|
#inline
fn fixed_as_bytes(buf : FixedArray[Byte]) -> Bytes = "%identity"

///|
/// A fixed-capacity circular byte buffer optimized for streaming I/O, framing,
/// and sliding byte windows without post-initialization reallocation.
///
/// Combines Linux `kfifo` / Java Agrona monotonic `head`/`tail` bitmask
/// indexing, two-segment native bulk blits (`write_bytes`, `write_overwrite`,
/// `read_into`, `peek_into`), and zero-copy cross-wrap scanning powered by
/// `@memscan` (`find_byte`, `find_byte2`, `find_any`, `count_byte`,
/// `is_valid_ascii`, `read_until`, `read_until_into`).
///
/// # Example
/// ```mbt check
/// test {
///   let br = @ring.ByteRing(16)
///   assert_eq(br.write_bytes(b"hello\nworld\n"), 12)
///   assert_eq(br.read_until(b'\n'), Some(b"hello\n"))
///   assert_eq(br.read_until(b'\n'), Some(b"world\n"))
///   assert_true(br.is_empty())
/// }
/// ```
pub struct ByteRing {
  priv buf : FixedArray[Byte]
  priv max_cap : Int32
  priv mask : Int32
  priv mut head : Int32
  priv mut tail : Int32
}

///|
/// Creates an empty `ByteRing` with fixed logical byte capacity `capacity`
/// (negative values are clamped to `0`; values above `2^29` are clamped to
/// `2^29`).
pub fn ByteRing::ByteRing(capacity : Int32) -> ByteRing {
  let max_cap = clamp_ring_cap(capacity)
  let phys_cap = ring_phys_cap(max_cap)
  let mask = if phys_cap == 0 { 0 } else { phys_cap - 1 }
  { buf: FixedArray::make(phys_cap, b'\x00'), max_cap, mask, head: 0, tail: 0, }
}

///|
/// Creates a `ByteRing` initialized from `src`.
///
/// When `capacity` is omitted, logical capacity equals `src.length()`.
/// When `capacity` is smaller than `src.length()`, the newest `capacity` bytes
/// (the tail of `src`) are retained.
pub fn ByteRing::from_bytes(src : BytesView, capacity? : Int32) -> ByteRing {
  let requested = match capacity {
    Some(c) => c
    None => src.length()
  }
  let max_cap = clamp_ring_cap(requested)
  let phys_cap = ring_phys_cap(max_cap)
  let mask = if phys_cap == 0 { 0 } else { phys_cap - 1 }
  let buf = FixedArray::make(phys_cap, b'\x00')
  let src_len = src.length()
  let take = if src_len > max_cap { max_cap } else { src_len }
  if take > 0 {
    buf.blit_from_bytes(
      0,
      src.data(),
      src.start_offset() + (src_len - take),
      take,
    )
  }
  { buf, max_cap, mask, head: 0, tail: take, }
}

///|
/// Returns the current number of buffered bytes in `O(1)` time.
#inline
pub fn ByteRing::length(self : ByteRing) -> Int32 {
  self.tail - self.head
}

///|
/// Returns the fixed logical capacity upper bound in `O(1)` time.
#inline
pub fn ByteRing::capacity(self : ByteRing) -> Int32 {
  self.max_cap
}

///|
/// Returns the number of writable bytes remaining before the buffer is full.
#inline
pub fn ByteRing::remaining_capacity(self : ByteRing) -> Int32 {
  self.max_cap - (self.tail - self.head)
}

///|
/// Returns `true` if `length() == 0`.
#inline
pub fn ByteRing::is_empty(self : ByteRing) -> Bool {
  self.head == self.tail
}

///|
/// Returns `true` if `length() == capacity()`.
#inline
pub fn ByteRing::is_full(self : ByteRing) -> Bool {
  self.tail - self.head == self.max_cap
}

///|
/// Resets the buffer to empty in `O(1)` time while keeping its fixed backing
/// storage intact.
#inline
pub fn ByteRing::clear(self : ByteRing) -> Unit {
  self.head = 0
  self.tail = 0
}

///|
/// Appends a single byte in `O(1)` time if space remains. Returns `false`
/// without modifying the buffer when full.
#inline
pub fn ByteRing::try_write_byte(self : ByteRing, b : Byte) -> Bool {
  let tail = self.tail
  guard tail - self.head < self.max_cap else { false }
  let mask = self.mask
  self.tail = tail + 1
  self.buf.unsafe_set(tail & mask, b)
  true
}

///|
/// Appends a single byte in `O(1)` time, evicting and returning the oldest
/// byte when full. If `capacity() == 0`, returns `Some(b)` immediately.
#inline
pub fn ByteRing::write_overwrite_byte(self : ByteRing, b : Byte) -> Byte? {
  let head = self.head
  let tail = self.tail
  let mask = self.mask
  let len = tail - head
  if len < self.max_cap {
    self.tail = tail + 1
    self.buf.unsafe_set(tail & mask, b)
    None
  } else if len > 0 {
    let buf = self.buf
    let evicted = buf.unsafe_get(head & mask)
    self.head = head + 1
    self.tail = tail + 1
    buf.unsafe_set(tail & mask, b)
    Some(evicted)
  } else {
    Some(b)
  }
}

///|
/// Removes and returns the oldest byte in `O(1)` time, or `None` if empty.
#inline
pub fn ByteRing::read_byte(self : ByteRing) -> Byte? {
  let head = self.head
  guard head != self.tail else { None }
  let mask = self.mask
  self.head = head + 1
  Some(self.buf.unsafe_get(head & mask))
}

///|
/// Returns the byte at logical `index` (`0` is oldest) in `O(1)` time, or
/// `None` if out of bounds.
#inline
pub fn ByteRing::peek_byte(self : ByteRing, index : Int32) -> Byte? {
  let head = self.head
  guard index >= 0 && index < self.tail - head else { None }
  Some(self.buf.unsafe_get((head + index) & self.mask))
}

///|
/// Writes as many bytes as fit from `src` using at most two contiguous native
/// blits and returns the number of bytes written (`0..=src.length()`).
pub fn ByteRing::write_bytes(self : ByteRing, src : BytesView) -> Int32 {
  let avail = self.max_cap - (self.tail - self.head)
  let src_len = src.length()
  let n = if src_len <= avail { src_len } else { avail }
  guard n > 0 else { 0 }
  let tail = self.tail
  let buf = self.buf
  let phys_tail = tail & self.mask
  let first_len = ring_first_len(phys_tail, n, buf.length())
  let second_len = n - first_len
  let raw = src.data()
  let base = src.start_offset()
  buf.blit_from_bytes(phys_tail, raw, base, first_len)
  if second_len > 0 {
    buf.blit_from_bytes(0, raw, base + first_len, second_len)
  }
  self.tail = tail + n
  n
}

///|
/// Appends all bytes from `src` in sliding-window mode, discarding the oldest
/// bytes whenever total length exceeds `capacity()`.
///
/// Returns the total number of discarded bytes (evicted buffered bytes plus
/// any prefix of `src` dropped when `src.length() > capacity()`).
pub fn ByteRing::write_overwrite(self : ByteRing, src : BytesView) -> Int32 {
  let src_len = src.length()
  guard src_len > 0 else { 0 }
  let cur_len = self.tail - self.head
  let max_cap = self.max_cap
  let dropped = ring_overwrite_drop(cur_len, max_cap, src_len)
  if max_cap == 0 {
    return dropped
  }
  let buf = self.buf
  let raw = src.data()
  let base = src.start_offset()
  if src_len >= max_cap {
    buf.blit_from_bytes(0, raw, base + (src_len - max_cap), max_cap)
    self.head = 0
    self.tail = max_cap
    return dropped
  }
  let tail = self.tail
  let phys_tail = tail & self.mask
  let first_len = ring_first_len(phys_tail, src_len, buf.length())
  let second_len = src_len - first_len
  buf.blit_from_bytes(phys_tail, raw, base, first_len)
  if second_len > 0 {
    buf.blit_from_bytes(0, raw, base + first_len, second_len)
  }
  self.head = self.head + dropped
  self.tail = tail + src_len
  dropped
}

///|
/// Copies up to `len` buffered bytes (defaulting to the rest of `dst` starting
/// at `offset`) into `dst` without consuming them, returning the byte count
/// copied.
pub fn ByteRing::peek_into(
  self : ByteRing,
  dst : FixedArray[Byte],
  offset~ : Int32 = 0,
  len? : Int32,
) -> Int32 {
  let avail = self.tail - self.head
  guard avail > 0 else { 0 }
  let req = match len {
    Some(l) => l
    None => dst.length() - offset
  }
  let dst_room = clamp_range_len(dst.length(), offset, req)
  let n = if avail <= dst_room { avail } else { dst_room }
  guard n > 0 else { 0 }
  let buf = self.buf
  let phys_head = self.head & self.mask
  let first_len = ring_first_len(phys_head, n, buf.length())
  let second_len = n - first_len
  FixedArray::unsafe_blit(dst, offset, buf, phys_head, first_len)
  if second_len > 0 {
    FixedArray::unsafe_blit(dst, offset + first_len, buf, 0, second_len)
  }
  n
}

///|
/// Reads and consumes up to `len` buffered bytes into `dst` starting at
/// `offset` using at most two native blits, returning the byte count read.
pub fn ByteRing::read_into(
  self : ByteRing,
  dst : FixedArray[Byte],
  offset~ : Int32 = 0,
  len? : Int32,
) -> Int32 {
  let n = match len {
    Some(l) => self.peek_into(dst, offset~, len=l)
    None => self.peek_into(dst, offset~)
  }
  self.head = self.head + n
  n
}

///|
/// Discards up to `n` oldest bytes in `O(1)` time and returns the actual count
/// skipped.
#inline
pub fn ByteRing::skip(self : ByteRing, n : Int32) -> Int32 {
  guard n > 0 else { 0 }
  let avail = self.tail - self.head
  let skipped = if n <= avail { n } else { avail }
  self.head = self.head + skipped
  skipped
}

///|
/// Reads and consumes up to `max_len` oldest bytes into a freshly allocated
/// `Bytes` value using a single allocation and at most two native blits.
pub fn ByteRing::read_bytes(self : ByteRing, max_len : Int32) -> Bytes {
  guard max_len > 0 else { b"" }
  let avail = self.tail - self.head
  let n = if max_len <= avail { max_len } else { avail }
  guard n > 0 else { b"" }
  let out = FixedArray::make(n, b'\x00')
  let buf = self.buf
  let head = self.head
  let phys_head = head & self.mask
  let first_len = ring_first_len(phys_head, n, buf.length())
  let second_len = n - first_len
  FixedArray::unsafe_blit(out, 0, buf, phys_head, first_len)
  if second_len > 0 {
    FixedArray::unsafe_blit(out, first_len, buf, 0, second_len)
  }
  self.head = head + n
  fixed_as_bytes(out)
}

///|
/// Copies all buffered bytes in oldest-to-newest order into a fresh `Bytes`
/// value without consuming them.
pub fn ByteRing::to_bytes(self : ByteRing) -> Bytes {
  let len = self.tail - self.head
  guard len > 0 else { b"" }
  let out = FixedArray::make(len, b'\x00')
  let buf = self.buf
  let phys_head = self.head & self.mask
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  FixedArray::unsafe_blit(out, 0, buf, phys_head, first_len)
  if second_len > 0 {
    FixedArray::unsafe_blit(out, first_len, buf, 0, second_len)
  }
  fixed_as_bytes(out)
}

///|
/// Finds the first logical offset (`0`-based from oldest byte) of `needle`
/// across wrap boundaries using zero-copy `@memscan.find_byte` (`V128` SIMD on
/// `wasm`/`native`, unrolled scalar on `wasm-gc`/`js`).
pub fn ByteRing::find_byte(self : ByteRing, needle : Byte) -> Int32? {
  let len = self.tail - self.head
  guard len > 0 else { None }
  let buf = self.buf
  let phys_head = self.head & self.mask
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  let raw = fixed_as_bytes(buf)
  match
    @memscan.find_byte(
      raw.unsafe_view(start=phys_head, end=phys_head + first_len),
      needle,
    ) {
    Some(pos) => Some(pos)
    None =>
      if second_len > 0 {
        match
          @memscan.find_byte(raw.unsafe_view(start=0, end=second_len), needle) {
          Some(pos) => Some(first_len + pos)
          None => None
        }
      } else {
        None
      }
  }
}

///|
/// Finds the first logical offset matching either `b1` or `b2` across wrap
/// boundaries using zero-copy `@memscan.find_byte2`.
pub fn ByteRing::find_byte2(self : ByteRing, b1 : Byte, b2 : Byte) -> Int32? {
  let len = self.tail - self.head
  guard len > 0 else { None }
  let buf = self.buf
  let phys_head = self.head & self.mask
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  let raw = fixed_as_bytes(buf)
  match
    @memscan.find_byte2(
      raw.unsafe_view(start=phys_head, end=phys_head + first_len),
      b1,
      b2,
    ) {
    Some(pos) => Some(pos)
    None =>
      if second_len > 0 {
        match
          @memscan.find_byte2(raw.unsafe_view(start=0, end=second_len), b1, b2) {
          Some(pos) => Some(first_len + pos)
          None => None
        }
      } else {
        None
      }
  }
}

///|
/// Finds the first logical offset matching any byte in `values` across wrap
/// boundaries using zero-copy `@memscan.SearchValues::find_any`.
pub fn ByteRing::find_any(
  self : ByteRing,
  values : @memscan.SearchValues,
) -> Int32? {
  let len = self.tail - self.head
  guard len > 0 else { None }
  let buf = self.buf
  let phys_head = self.head & self.mask
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  let raw = fixed_as_bytes(buf)
  match
    values.find_any(raw.unsafe_view(start=phys_head, end=phys_head + first_len)) {
    Some(pos) => Some(pos)
    None =>
      if second_len > 0 {
        match values.find_any(raw.unsafe_view(start=0, end=second_len)) {
          Some(pos) => Some(first_len + pos)
          None => None
        }
      } else {
        None
      }
  }
}

///|
/// Counts occurrences of `needle` across wrap boundaries using zero-copy
/// `@memscan.count_byte`.
pub fn ByteRing::count_byte(self : ByteRing, needle : Byte) -> Int32 {
  let len = self.tail - self.head
  guard len > 0 else { 0 }
  let buf = self.buf
  let phys_head = self.head & self.mask
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  let raw = fixed_as_bytes(buf)
  let c1 = @memscan.count_byte(
    raw.unsafe_view(start=phys_head, end=phys_head + first_len),
    needle,
  )
  if second_len > 0 {
    c1 + @memscan.count_byte(raw.unsafe_view(start=0, end=second_len), needle)
  } else {
    c1
  }
}

///|
/// Returns `true` if every buffered byte is valid 7-bit ASCII (`<= 0x7F`)
/// using zero-copy `@memscan.is_valid_ascii`.
pub fn ByteRing::is_valid_ascii(self : ByteRing) -> Bool {
  let len = self.tail - self.head
  guard len > 0 else { true }
  let buf = self.buf
  let phys_head = self.head & self.mask
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  let raw = fixed_as_bytes(buf)
  guard @memscan.is_valid_ascii(
    raw.unsafe_view(start=phys_head, end=phys_head + first_len),
  ) else {
    false
  }
  if second_len > 0 {
    @memscan.is_valid_ascii(raw.unsafe_view(start=0, end=second_len))
  } else {
    true
  }
}

///|
/// Scans across wrap boundaries for `delim` via `@memscan.find_byte`; if found,
/// consumes and returns the complete frame up to and including `delim` as a
/// freshly allocated `Bytes` value. Returns `None` without consuming any bytes
/// if `delim` is not present.
pub fn ByteRing::read_until(self : ByteRing, delim : Byte) -> Bytes? {
  match self.find_byte(delim) {
    Some(pos) => Some(self.read_bytes(pos + 1))
    None => None
  }
}

///|
/// Scans across wrap boundaries for `delim` via `@memscan.find_byte`; if found,
/// appends the complete frame (up to and including `delim`) into `dst`,
/// consumes those bytes, and returns `true`. Returns `false` without modifying
/// `self` or `dst` when `delim` is absent.
pub fn ByteRing::read_until_into(
  self : ByteRing,
  delim : Byte,
  dst : Array[Byte],
) -> Bool {
  match self.find_byte(delim) {
    Some(pos) => {
      let n = pos + 1
      let buf = self.buf
      let head = self.head
      let phys_head = head & self.mask
      let first_len = ring_first_len(phys_head, n, buf.length())
      let second_len = n - first_len
      dst.reserve_capacity(dst.length() + n)
      dst.append(buf[phys_head:phys_head + first_len])
      if second_len > 0 {
        dst.append(buf[0:second_len])
      }
      self.head = head + n
      true
    }
    None => false
  }
}

///|
/// Appends all buffered bytes in oldest-to-newest order into `dst` using
/// contiguous bulk blits (Go-style caller-buffer reuse).
pub fn ByteRing::append_to(self : ByteRing, dst : Array[Byte]) -> Unit {
  let len = self.tail - self.head
  guard len > 0 else { return }
  let buf = self.buf
  let phys_head = self.head & self.mask
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  dst.reserve_capacity(dst.length() + len)
  dst.append(buf[phys_head:phys_head + first_len])
  if second_len > 0 {
    dst.append(buf[0:second_len])
  }
}

///|
/// Moves all buffered bytes in oldest-to-newest order into `dst` and clears
/// this buffer while keeping its fixed backing storage intact (Go-style
/// caller-buffer reuse).
pub fn ByteRing::drain_into(self : ByteRing, dst : Array[Byte]) -> Unit {
  let len = self.tail - self.head
  guard len > 0 else { return }
  let buf = self.buf
  let phys_head = self.head & self.mask
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  dst.reserve_capacity(dst.length() + len)
  dst.append(buf[phys_head:phys_head + first_len])
  if second_len > 0 {
    dst.append(buf[0:second_len])
  }
  self.head = 0
  self.tail = 0
}

///|
/// Returns a lazy iterator yielding all buffered bytes in oldest-to-newest
/// order.
pub fn ByteRing::iter(self : ByteRing) -> Iter[Byte] {
  let mut idx = 0
  let head = self.head
  let len = self.tail - head
  let mask = self.mask
  let buf = self.buf
  Iter(
    fn() {
      guard idx < len else { None }
      let res = buf.unsafe_get((head + idx) & mask)
      idx += 1
      Some(res)
    },
    size_hint=len,
  )
}

///|
pub impl Eq for ByteRing with fn equal(self, other) {
  let head_a = self.head
  let len = self.tail - head_a
  let head_b = other.head
  guard len == other.tail - head_b else { false }
  let buf_a = self.buf
  let buf_b = other.buf
  let mask_a = self.mask
  let mask_b = other.mask
  for i in 0..<len {
    guard buf_a.unsafe_get((head_a + i) & mask_a) ==
      buf_b.unsafe_get((head_b + i) & mask_b) else {
      return false
    }
  }
  true
}

///|
pub impl @debug.Debug for ByteRing with fn to_repr(self) {
  @debug.Repr::opaque_("ByteRing", Repr(self.to_bytes()))
}
