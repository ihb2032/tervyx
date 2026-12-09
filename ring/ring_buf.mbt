// SAFETY NOTE
// `buf` is an `UninitializedArray[T]` of length `phys_cap`, where `phys_cap` is
// either `0` (when `max_cap == 0`, with `mask == 0`, `head == 0`, `tail == 0`)
// or the smallest power of two `>= max_cap` (with `mask == phys_cap - 1`,
// `0 <= tail - head <= max_cap <= phys_cap <= 2^29` in 32-bit two's-complement
// arithmetic — the Linux `kfifo` / LMAX Disruptor monotonic-index invariant).
// Because `mask = 2^k - 1` clears the sign bit, `(idx & mask)` lies strictly in
// `[0, phys_cap)` for every `Int32` even across 32-bit wrap-around.
// Initialized slots are `{(head + i) & mask | 0 <= i < tail - head}`, which
// decompose via the formally proved `ring_first_len` into at most two
// contiguous ranges `[phys_head, phys_head + first)` and `[0, len - first)`.
// Every `unsafe_get`, `unsafe_set`, and `unsafe_view` operates strictly inside
// those bounds, and removed slots are never read after `head` or `tail` moves.

///|
/// A fixed-capacity circular buffer that never reallocates after construction.
///
/// Combines Linux `kfifo` / LMAX Disruptor monotonic `head`/`tail` indices with
/// power-of-two bitmask indexing (Agrona / Rust `ringbuf`), bounded
/// back-pressure (`try_push_back` / `try_push_front`), sliding-window eviction
/// (`push_overwrite` / `push_overwrite_front`, Boost `circular_buffer` / Python
/// `deque(maxlen)`), zero-copy dual-slice views (`as_views`), and Go-style
/// caller-buffer reuse (`append_to` / `drain_into`).
///
/// Backed by `UninitializedArray[T]` with zero `Option` boxing. When
/// `capacity` is not a power of two, the physical backing array is rounded up
/// to the next power of two for branchless bitmask indexing while preserving
/// the exact logical upper bound `capacity`.
///
/// # Example
/// ```mbt check
/// test {
///   let rb : @ring.RingBuf[Int32] = RingBuf(3)
///   assert_eq(rb.push_overwrite(1), None)
///   assert_eq(rb.push_overwrite(2), None)
///   assert_eq(rb.push_overwrite(3), None)
///   assert_eq(rb.push_overwrite(4), Some(1))
///   debug_inspect(rb, content="<RingBuf: [2, 3, 4]>")
/// }
/// ```
pub struct RingBuf[T] {
  priv buf : UninitializedArray[T]
  priv max_cap : Int32
  priv mask : Int32
  priv mut head : Int32
  priv mut tail : Int32
}

///|
/// Creates an empty `RingBuf` with fixed logical upper bound `capacity`
/// (negative values are clamped to `0`; values above `2^29` are clamped to
/// `2^29`).
pub fn[T] RingBuf::RingBuf(capacity : Int32) -> RingBuf[T] {
  let max_cap = clamp_ring_cap(capacity)
  let phys_cap = ring_phys_cap(max_cap)
  let mask = if phys_cap == 0 { 0 } else { phys_cap - 1 }
  { buf: UninitializedArray::make(phys_cap), max_cap, mask, head: 0, tail: 0, }
}

///|
/// Creates a `RingBuf` initialized from `xs` without retaining the caller's
/// view.
///
/// When `capacity` is omitted, the logical capacity equals `xs.length()`.
/// When `capacity` is smaller than `xs.length()`, the newest `capacity`
/// elements (the tail of `xs`) are kept, matching sliding-window semantics.
pub fn[T] RingBuf::from_array(
  xs : ArrayView[T],
  capacity? : Int32,
) -> RingBuf[T] {
  let requested = match capacity {
    Some(c) => c
    None => xs.length()
  }
  let max_cap = clamp_ring_cap(requested)
  let phys_cap = ring_phys_cap(max_cap)
  let mask = if phys_cap == 0 { 0 } else { phys_cap - 1 }
  let buf = UninitializedArray::make(phys_cap)
  let src_len = xs.length()
  let take = if src_len > max_cap { max_cap } else { src_len }
  let start = src_len - take
  for i in 0..<take {
    buf.unsafe_set(i, xs[start + i])
  }
  { buf, max_cap, mask, head: 0, tail: take, }
}

///|
/// Consumes `iter` into a fixed-capacity `RingBuf`, retaining the newest
/// `capacity` elements in arrival order without ever reallocating.
pub fn[T] RingBuf::from_iter(iter : Iter[T], capacity : Int32) -> RingBuf[T] {
  let rb = RingBuf(capacity)
  for v in iter {
    ignore(rb.push_overwrite(v))
  }
  rb
}

///|
/// Returns the current number of elements in `O(1)` time.
#inline
pub fn[T] RingBuf::length(self : RingBuf[T]) -> Int32 {
  self.tail - self.head
}

///|
/// Returns the fixed logical capacity upper bound in `O(1)` time.
#inline
pub fn[T] RingBuf::capacity(self : RingBuf[T]) -> Int32 {
  self.max_cap
}

///|
/// Returns the number of elements that can be pushed before the buffer becomes
/// full.
#inline
pub fn[T] RingBuf::remaining_capacity(self : RingBuf[T]) -> Int32 {
  self.max_cap - (self.tail - self.head)
}

///|
/// Returns `true` if `length() == 0`.
#inline
pub fn[T] RingBuf::is_empty(self : RingBuf[T]) -> Bool {
  self.head == self.tail
}

///|
/// Returns `true` if `length() == capacity()`.
#inline
pub fn[T] RingBuf::is_full(self : RingBuf[T]) -> Bool {
  self.tail - self.head == self.max_cap
}

///|
/// Returns the oldest (front) element in `O(1)` time, or `None` if empty.
#inline
pub fn[T] RingBuf::front(self : RingBuf[T]) -> T? {
  guard self.head != self.tail else { None }
  Some(self.buf.unsafe_get(self.head & self.mask))
}

///|
/// Returns the newest (back) element in `O(1)` time, or `None` if empty.
#inline
pub fn[T] RingBuf::back(self : RingBuf[T]) -> T? {
  guard self.head != self.tail else { None }
  Some(self.buf.unsafe_get((self.tail - 1) & self.mask))
}

///|
/// Returns the element at logical `index` (`0` is front) in `O(1)` time, or
/// `None` if out of bounds.
#inline
pub fn[T] RingBuf::get(self : RingBuf[T], index : Int32) -> T? {
  let head = self.head
  guard index >= 0 && index < self.tail - head else { None }
  Some(self.buf.unsafe_get((head + index) & self.mask))
}

///|
/// Replaces the element at logical `index` with `value` in `O(1)` time.
/// Returns `false` if out of bounds.
#inline
#owned(value)
pub fn[T] RingBuf::set(self : RingBuf[T], index : Int32, value : T) -> Bool {
  let head = self.head
  guard index >= 0 && index < self.tail - head else { false }
  self.buf.unsafe_set((head + index) & self.mask, value)
  true
}

///|
/// Appends `value` to the back in `O(1)` time if space remains.
/// Returns `false` without modifying the buffer when full.
#inline
#owned(value)
pub fn[T] RingBuf::try_push_back(self : RingBuf[T], value : T) -> Bool {
  let tail = self.tail
  guard tail - self.head < self.max_cap else { false }
  let mask = self.mask
  self.tail = tail + 1
  self.buf.unsafe_set(tail & mask, value)
  true
}

///|
/// Prepends `value` to the front in `O(1)` time if space remains.
/// Returns `false` without modifying the buffer when full.
#inline
#owned(value)
pub fn[T] RingBuf::try_push_front(self : RingBuf[T], value : T) -> Bool {
  let head = self.head
  guard self.tail - head < self.max_cap else { false }
  let mask = self.mask
  let new_head = head - 1
  self.head = new_head
  self.buf.unsafe_set(new_head & mask, value)
  true
}

///|
/// Appends `value` to the back in `O(1)` time, evicting and returning the
/// oldest (front) element when full.
///
/// If `capacity() == 0`, returns `Some(value)` immediately without storing it.
#inline
#owned(value)
pub fn[T] RingBuf::push_overwrite(self : RingBuf[T], value : T) -> T? {
  let head = self.head
  let tail = self.tail
  let mask = self.mask
  let len = tail - head
  if len < self.max_cap {
    self.tail = tail + 1
    self.buf.unsafe_set(tail & mask, value)
    None
  } else if len > 0 {
    let buf = self.buf
    let evicted = buf.unsafe_get(head & mask)
    self.head = head + 1
    self.tail = tail + 1
    buf.unsafe_set(tail & mask, value)
    Some(evicted)
  } else {
    Some(value)
  }
}

///|
/// Prepends `value` to the front in `O(1)` time, evicting and returning the
/// newest (back) element when full.
///
/// If `capacity() == 0`, returns `Some(value)` immediately without storing it.
#inline
#owned(value)
pub fn[T] RingBuf::push_overwrite_front(self : RingBuf[T], value : T) -> T? {
  let head = self.head
  let tail = self.tail
  let mask = self.mask
  let len = tail - head
  if len < self.max_cap {
    let new_head = head - 1
    self.head = new_head
    self.buf.unsafe_set(new_head & mask, value)
    None
  } else if len > 0 {
    let buf = self.buf
    let new_tail = tail - 1
    let new_head = head - 1
    let evicted = buf.unsafe_get(new_tail & mask)
    self.head = new_head
    self.tail = new_tail
    buf.unsafe_set(new_head & mask, value)
    Some(evicted)
  } else {
    Some(value)
  }
}

///|
/// Removes and returns the oldest (front) element in `O(1)` time, or `None` if
/// empty.
#inline
pub fn[T] RingBuf::pop_front(self : RingBuf[T]) -> T? {
  let head = self.head
  guard head != self.tail else { None }
  let mask = self.mask
  self.head = head + 1
  Some(self.buf.unsafe_get(head & mask))
}

///|
/// Removes and returns the newest (back) element in `O(1)` time, or `None` if
/// empty.
#inline
pub fn[T] RingBuf::pop_back(self : RingBuf[T]) -> T? {
  let tail = self.tail
  guard self.head != tail else { None }
  let mask = self.mask
  let new_tail = tail - 1
  self.tail = new_tail
  Some(self.buf.unsafe_get(new_tail & mask))
}

///|
/// Removes all elements in `O(1)` time while keeping the fixed backing array
/// intact.
#inline
pub fn[T] RingBuf::clear(self : RingBuf[T]) -> Unit {
  self.head = 0
  self.tail = 0
}

///|
/// Returns up to two contiguous zero-copy `ArrayView` slices covering all
/// elements in logical front-to-back order.
///
/// The second slice is empty whenever elements do not wrap across the end of
/// the backing array.
///
/// Note: The returned slices alias internal backing storage directly without
/// copying; subsequent mutations of `self` overwrite the underlying elements.
pub fn[T] RingBuf::as_views(self : RingBuf[T]) -> (ArrayView[T], ArrayView[T]) {
  let len = self.tail - self.head
  guard len > 0 else { ([], []) }
  let phys_head = self.head & self.mask
  let buf = self.buf
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  let first = buf.unsafe_view(start=phys_head, end=phys_head + first_len)
  let second : ArrayView[T] = if second_len == 0 {
    []
  } else {
    buf.unsafe_view(start=0, end=second_len)
  }
  (first, second)
}

///|
/// Retains only elements for which `pred(elem)` returns `true`, preserving
/// front-to-back order in `O(n)` time with zero allocations.
#locals(pred)
pub fn[T] RingBuf::retain(
  self : RingBuf[T],
  pred : (T) -> Bool raise?,
) -> Unit raise? {
  let head = self.head
  let len = self.tail - head
  guard len > 0 else { return }
  let mask = self.mask
  let phys_head = head & mask
  let buf = self.buf
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  let mut write = 0
  let mut read_logical = 0
  errdefer (if write != read_logical {
    for i in read_logical..<len {
      buf.unsafe_set(
        (phys_head + write) & mask,
        buf.unsafe_get((phys_head + i) & mask),
      )
      write += 1
    }
    self.head = phys_head
    self.tail = phys_head + write
  })
  let first_end = phys_head + first_len
  for phys in phys_head..<first_end {
    let v = buf.unsafe_get(phys)
    if pred(v) {
      if write != read_logical {
        buf.unsafe_set((phys_head + write) & mask, v)
      }
      write += 1
    }
    read_logical += 1
  }
  for phys in 0..<second_len {
    let v = buf.unsafe_get(phys)
    if pred(v) {
      if write != read_logical {
        buf.unsafe_set((phys_head + write) & mask, v)
      }
      write += 1
    }
    read_logical += 1
  }
  if write == 0 {
    self.head = 0
    self.tail = 0
  } else {
    self.head = phys_head
    self.tail = phys_head + write
  }
}

///|
/// Removes all elements for which `pred(elem)` returns `true`, appending them
/// in front-to-back order into `dst` while compacting remaining elements in
/// place (Rust `extract_if` + Go `dst` buffer reuse).
#locals(pred)
pub fn[T] RingBuf::extract_if(
  self : RingBuf[T],
  pred : (T) -> Bool raise?,
  dst : Array[T],
) -> Unit raise? {
  let head = self.head
  let len = self.tail - head
  guard len > 0 else { return }
  let mask = self.mask
  let phys_head = head & mask
  let buf = self.buf
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  let mut write = 0
  let mut read_logical = 0
  errdefer (if write != read_logical {
    for i in read_logical..<len {
      buf.unsafe_set(
        (phys_head + write) & mask,
        buf.unsafe_get((phys_head + i) & mask),
      )
      write += 1
    }
    self.head = phys_head
    self.tail = phys_head + write
  })
  let first_end = phys_head + first_len
  for phys in phys_head..<first_end {
    let v = buf.unsafe_get(phys)
    if pred(v) {
      dst.push(v)
    } else {
      if write != read_logical {
        buf.unsafe_set((phys_head + write) & mask, v)
      }
      write += 1
    }
    read_logical += 1
  }
  for phys in 0..<second_len {
    let v = buf.unsafe_get(phys)
    if pred(v) {
      dst.push(v)
    } else {
      if write != read_logical {
        buf.unsafe_set((phys_head + write) & mask, v)
      }
      write += 1
    }
    read_logical += 1
  }
  if write == 0 {
    self.head = 0
    self.tail = 0
  } else {
    self.head = phys_head
    self.tail = phys_head + write
  }
}

///|
fn[T] ring_buf_append_to(src : RingBuf[T], dst : Array[T]) -> Unit {
  let len = src.tail - src.head
  guard len > 0 else { return }
  let phys_head = src.head & src.mask
  let buf = src.buf
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  dst.reserve_capacity(dst.length() + len)
  dst.append(buf.unsafe_view(start=phys_head, end=phys_head + first_len))
  if second_len > 0 {
    dst.append(buf.unsafe_view(start=0, end=second_len))
  }
}

///|
/// Appends all elements in front-to-back order into `dst` using contiguous
/// bulk blits (Go-style caller-buffer reuse).
pub fn[T] RingBuf::append_to(self : RingBuf[T], dst : Array[T]) -> Unit {
  ring_buf_append_to(self, dst)
}

///|
/// Moves all elements in front-to-back order into `dst` and clears this buffer
/// while keeping its fixed backing array intact (Go-style caller-buffer reuse).
pub fn[T] RingBuf::drain_into(self : RingBuf[T], dst : Array[T]) -> Unit {
  ring_buf_append_to(self, dst)
  self.clear()
}

///|
/// Copies all elements in front-to-back order into a fresh `Array[T]`.
pub fn[T] RingBuf::to_array(self : RingBuf[T]) -> Array[T] {
  let out : Array[T] = Array(capacity=self.tail - self.head)
  self.append_to(out)
  out
}

///|
/// Applies `f` to every element in front-to-back order using wrap-free
/// contiguous segment loops.
#locals(f)
pub fn[T] RingBuf::each(
  self : RingBuf[T],
  f : (T) -> Unit raise?,
) -> Unit raise? {
  let len = self.tail - self.head
  guard len > 0 else { return }
  let phys_head = self.head & self.mask
  let buf = self.buf
  let first_len = ring_first_len(phys_head, len, buf.length())
  let second_len = len - first_len
  let first_end = phys_head + first_len
  for phys in phys_head..<first_end {
    f(buf.unsafe_get(phys))
  }
  for phys in 0..<second_len {
    f(buf.unsafe_get(phys))
  }
}

///|
/// Returns a lazy iterator yielding all elements in front-to-back order.
pub fn[T] RingBuf::iter(self : RingBuf[T]) -> Iter[T] {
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
pub impl[T : Eq] Eq for RingBuf[T] with fn equal(self, other) {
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
pub impl[T : @debug.Debug] @debug.Debug for RingBuf[T] with fn to_repr(self) {
  @debug.Repr::opaque_("RingBuf", Repr(self.to_array()))
}
