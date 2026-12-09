// SAFETY NOTE
// `data : UninitializedArray[T]` has length `cap`, with valid elements in
// `0..<len <= cap` satisfying the 4-ary min-heap invariant:
// for every `i in 1..<len`, `data[(i - 1) / 4] <= data[i]`.
// Children of node `i` occupy contiguous indices `i * 4 + 1 ..< min(i * 4 + 5, len)`.
// `sift_up` and `sift_down` use hole-based shifting (keeping the moving item
// in a local variable and writing it once at its final index) and an unrolled
// 4-way tournament comparison for full internal quads.

///|
/// A cache-friendly 4-ary min-heap backed by a flat `UninitializedArray[T]`
/// buffer.
///
/// Inspired by Rust `dary_heap`, C++ Boost `d_ary_heap`, Python `heapq`
/// (`push_pop`, `replace_top`), and Go `Append`-into-dst (`append_to`,
/// `drain_into`, `drain_sorted_into`):
/// - Half the tree height (`log4 n`) of a binary heap, cutting `push` shifts
///   and cache misses in half;
/// - Unrolled 4-way tournament `sift_down` over 4 contiguous sibling slots;
/// - Floyd's `O(n)` bottom-up `heapify` in `DaryHeap(values)` and `from_iter`;
/// - Single-sift fused `push_pop` and `replace_top` (zero writes when a pushed
///   element is already `<= peek()`).
///
/// # Example
/// ```mbt check
/// test {
///   let h = @heap.DaryHeap([5, 1, 4, 2, 3])
///   assert_eq(h.peek(), Some(1))
///   assert_eq(h.push_pop(0), 0)
///   assert_eq(h.replace_top(6), Some(1))
///   let sorted : Array[Int32] = []
///   h.drain_sorted_into(sorted)
///   assert_eq(sorted, [2, 3, 4, 5, 6])
/// }
/// ```
pub struct DaryHeap[T] {
  priv mut data : UninitializedArray[T]
  priv mut len : Int32
  priv mut cap : Int32
}

///|
fn[T] DaryHeap::empty_with_cap(capacity : Int32) -> DaryHeap[T] {
  let cap = topk_clamp_k(capacity)
  { data: UninitializedArray::make(cap), len: 0, cap, }
}

///|
/// Hole-based sift-up inserting `item` starting at `start_hole` in `0..<len`.
#inline
fn[T : Compare] DaryHeap::sift_up(
  self : DaryHeap[T],
  start_hole : Int32,
  item : T,
) -> Unit {
  let data = self.data
  let mut hole = start_hole
  while hole > 0 {
    let parent = dary4_parent(hole)
    let pv = data.unsafe_get(parent)
    if item < pv {
      data.unsafe_set(hole, pv)
      hole = parent
    } else {
      break
    }
  }
  data.unsafe_set(hole, item)
}

///|
/// Hole-based sift-down placing `item` starting at `start_hole` within
/// `0..<len`, using an unrolled 4-way tournament comparison on full quads.
fn[T : Compare] DaryHeap::sift_down(
  self : DaryHeap[T],
  start_hole : Int32,
  item : T,
) -> Unit {
  let data = self.data
  let len = self.len
  if len < 2 {
    data.unsafe_set(start_hole, item)
    return
  }
  let last_parent = heap_last_parent(len)
  let last_full = len - 4
  let mut hole = start_hole
  // Fast unrolled loop while `hole` has children (so `hole <= HEAP_MAX_PARENT`).
  while hole <= last_parent {
    let first = dary4_first_child(hole)
    if first > last_full {
      let mut min_i = first
      let mut min_v = data.unsafe_get(first)
      for j = first + 1; j < len; j = j + 1 {
        let vj = data.unsafe_get(j)
        if vj < min_v {
          min_i = j
          min_v = vj
        }
      }
      if min_v < item {
        data.unsafe_set(hole, min_v)
        hole = min_i
      }
      break
    }
    let v0 = data.unsafe_get(first)
    let v1 = data.unsafe_get(first + 1)
    let v2 = data.unsafe_get(first + 2)
    let v3 = data.unsafe_get(first + 3)
    let mut min_i = first
    let mut min_v = v0
    if v1 < min_v {
      min_i = first + 1
      min_v = v1
    }
    let mut r_i = first + 2
    let mut r_v = v2
    if v3 < r_v {
      r_i = first + 3
      r_v = v3
    }
    if r_v < min_v {
      min_i = r_i
      min_v = r_v
    }
    if min_v < item {
      data.unsafe_set(hole, min_v)
      hole = min_i
    } else {
      break
    }
  }
  data.unsafe_set(hole, item)
}

///|
/// Restores the 4-ary min-heap invariant over `data[0..<len]` in `O(n)` time
/// using Floyd's bottom-up heapify.
fn[T : Compare] DaryHeap::heapify(self : DaryHeap[T]) -> Unit {
  let len = self.len
  guard len >= 2 else { return }
  let data = self.data
  for i = heap_last_parent(len); i >= 0; i = i - 1 {
    self.sift_down(i, data.unsafe_get(i))
  }
}

///|
#inline(never)
fn[T] DaryHeap::grow(self : DaryHeap[T], min_needed : Int32) -> Unit {
  let new_cap = heap_next_cap(self.cap, min_needed)
  let new_data : UninitializedArray[T] = UninitializedArray::make(new_cap)
  let old_data = self.data
  let len = self.len
  for i in 0..<len {
    new_data.unsafe_set(i, old_data.unsafe_get(i))
  }
  self.data = new_data
  self.cap = new_cap
}

///|
/// Builds a 4-ary min-heap from `values` in `O(n)` time using Floyd's
/// bottom-up heapify, with optional minimum backing capacity `capacity`.
#alias(from_array)
pub fn[T : Compare] DaryHeap::DaryHeap(
  values : ArrayView[T],
  capacity~ : Int32 = 0,
) -> DaryHeap[T] {
  let n = values.length()
  let req = if n > capacity { n } else { capacity }
  let h : DaryHeap[T] = DaryHeap::empty_with_cap(req)
  let data = h.data
  for i in 0..<n {
    data.unsafe_set(i, values[i])
  }
  h.len = n
  h.heapify()
  h
}

///|
/// Builds a 4-ary min-heap by collecting elements from `iter` and running
/// Floyd's `O(n)` bottom-up heapify.
pub fn[T : Compare] DaryHeap::from_iter(iter : Iter[T]) -> DaryHeap[T] {
  let h : DaryHeap[T] = DaryHeap::empty_with_cap(0)
  for x in iter {
    if h.len == h.cap {
      h.grow(h.len + 1)
    }
    h.data.unsafe_set(h.len, x)
    h.len += 1
  }
  h.heapify()
  h
}

///|
/// Returns the number of elements in the heap in `O(1)` time.
#inline
pub fn[T] DaryHeap::length(self : DaryHeap[T]) -> Int32 {
  self.len
}

///|
/// Returns `true` if `length() == 0`.
#inline
pub fn[T] DaryHeap::is_empty(self : DaryHeap[T]) -> Bool {
  self.len == 0
}

///|
/// Returns the current backing array capacity in `O(1)` time.
#inline
pub fn[T] DaryHeap::capacity(self : DaryHeap[T]) -> Int32 {
  self.cap
}

///|
/// Ensures room for at least `additional` new elements without reallocating.
pub fn[T] DaryHeap::reserve(self : DaryHeap[T], additional : Int32) -> Unit {
  guard additional > 0 else { return }
  let needed = heap_reserve_target(self.len, additional, HEAP_MAX_CAP)
  if needed > self.cap {
    self.grow(needed)
  }
}

///|
/// Compacts the backing buffer to `length()`.
pub fn[T] DaryHeap::shrink_to_fit(self : DaryHeap[T]) -> Unit {
  let len = self.len
  guard self.cap > len else { return }
  let new_data : UninitializedArray[T] = UninitializedArray::make(len)
  let old_data = self.data
  for i in 0..<len {
    new_data.unsafe_set(i, old_data.unsafe_get(i))
  }
  self.data = new_data
  self.cap = len
}

///|
/// Removes all elements while retaining allocated backing capacity and
/// releasing stored element references for GC.
pub fn[T] DaryHeap::clear(self : DaryHeap[T]) -> Unit {
  if self.len > 0 {
    self.data = UninitializedArray::make(self.cap)
    self.len = 0
  }
}

///|
/// Returns the minimum element in `O(1)` time without removing it, or `None`
/// if empty.
#inline
pub fn[T] DaryHeap::peek(self : DaryHeap[T]) -> T? {
  guard self.len > 0 else { None }
  Some(self.data.unsafe_get(0))
}

///|
/// Inserts `value` into the min-heap in `O(log4 n)` amortized time.
#owned(value)
pub fn[T : Compare] DaryHeap::push(self : DaryHeap[T], value : T) -> Unit {
  let idx = self.len
  if idx == self.cap {
    self.grow(idx + 1)
  }
  self.len = idx + 1
  self.sift_up(idx, value)
}

///|
/// Removes and returns the minimum element in `O(log4 n)` time, or `None` if
/// empty.
pub fn[T : Compare] DaryHeap::pop(self : DaryHeap[T]) -> T? {
  let len = self.len
  guard len > 0 else { None }
  let data = self.data
  let min = data.unsafe_get(0)
  let new_len = len - 1
  self.len = new_len
  if new_len > 0 {
    let last = data.unsafe_get(new_len)
    self.sift_down(0, last)
  }
  Some(min)
}

///|
/// Fused push-then-pop (Python `heapq.heappushpop`): returns `value` directly
/// in `O(1)` time without mutating the heap if empty or `value <= peek()`;
/// otherwise replaces the root and performs a single `sift_down`, returning
/// the previous minimum.
#owned(value)
pub fn[T : Compare] DaryHeap::push_pop(self : DaryHeap[T], value : T) -> T {
  guard self.len > 0 else { value }
  let min = self.data.unsafe_get(0)
  if value <= min {
    value
  } else {
    self.sift_down(0, value)
    min
  }
}

///|
/// Fused pop-then-push (Python `heapq.heapreplace`): if non-empty, replaces
/// the minimum element with `value` via a single `sift_down` and returns
/// `Some(old_min)`; if empty, leaves the heap empty and returns `None`.
#owned(value)
pub fn[T : Compare] DaryHeap::replace_top(self : DaryHeap[T], value : T) -> T? {
  guard self.len > 0 else { None }
  let min = self.data.unsafe_get(0)
  self.sift_down(0, value)
  Some(min)
}

///|
/// Retains elements where `pred(x)` returns `true` and restores the heap
/// invariant in `O(n)` time via Floyd's bottom-up heapify.
#locals(pred)
pub fn[T : Compare] DaryHeap::retain(
  self : DaryHeap[T],
  pred : (T) -> Bool raise?,
) -> Unit raise? {
  let len = self.len
  guard len > 0 else { return }
  let data = self.data
  let mut write = 0
  let mut cur = 0
  errdefer (if write != cur {
    for i in cur..<len {
      data.unsafe_set(write, data.unsafe_get(i))
      write += 1
    }
    self.len = write
    self.heapify()
  })
  for read in 0..<len {
    cur = read
    let v = data.unsafe_get(read)
    if pred(v) {
      if write != read {
        data.unsafe_set(write, v)
      }
      write += 1
    }
  }
  if write != len {
    self.len = write
    self.heapify()
  }
}

///|
/// Removes elements where `pred(x)` returns `true`, appends them into `dst`,
/// and restores the heap invariant in `O(n)` time.
#locals(pred)
pub fn[T : Compare] DaryHeap::extract_if(
  self : DaryHeap[T],
  pred : (T) -> Bool raise?,
  dst : Array[T],
) -> Unit raise? {
  let len = self.len
  guard len > 0 else { return }
  let data = self.data
  let mut write = 0
  let mut cur = 0
  errdefer (if write != cur {
    for i in cur..<len {
      data.unsafe_set(write, data.unsafe_get(i))
      write += 1
    }
    self.len = write
    self.heapify()
  })
  for read in 0..<len {
    cur = read
    let v = data.unsafe_get(read)
    if pred(v) {
      dst.push(v)
    } else {
      if write != read {
        data.unsafe_set(write, v)
      }
      write += 1
    }
  }
  if write != len {
    self.len = write
    self.heapify()
  }
}

///|
/// Visits each element in internal heap-array order without closure allocation.
#locals(f)
pub fn[T] DaryHeap::each(
  self : DaryHeap[T],
  f : (T) -> Unit raise?,
) -> Unit raise? {
  let data = self.data
  let len = self.len
  for i in 0..<len {
    f(data.unsafe_get(i))
  }
}

///|
/// Returns a lazy iterator yielding elements in internal heap-array order.
pub fn[T] DaryHeap::iter(self : DaryHeap[T]) -> Iter[T] {
  let mut i = 0
  let len = self.len
  let data = self.data
  Iter(
    fn() {
      guard i < len else { None }
      let v = data.unsafe_get(i)
      i += 1
      Some(v)
    },
    size_hint=len,
  )
}

///|
fn[T] dary_heap_append_to(src : DaryHeap[T], dst : Array[T]) -> Unit {
  let len = src.len
  guard len > 0 else { return }
  dst.reserve_capacity(dst.length() + len)
  let data = src.data
  for i in 0..<len {
    dst.push(data.unsafe_get(i))
  }
}

///|
/// Appends elements in internal heap-array order into `dst` (Go-style
/// caller-buffer reuse).
pub fn[T] DaryHeap::append_to(self : DaryHeap[T], dst : Array[T]) -> Unit {
  dary_heap_append_to(self, dst)
}

///|
/// Moves elements in internal heap-array order into `dst` and clears the heap
/// while retaining allocated capacity.
pub fn[T] DaryHeap::drain_into(self : DaryHeap[T], dst : Array[T]) -> Unit {
  dary_heap_append_to(self, dst)
  self.clear()
}

///|
/// Pops elements in ascending sorted order into `dst` (`O(n log4 n)`) and
/// empties the heap while retaining allocated capacity.
pub fn[T : Compare] DaryHeap::drain_sorted_into(
  self : DaryHeap[T],
  dst : Array[T],
) -> Unit {
  let len = self.len
  guard len > 0 else { return }
  dst.reserve_capacity(dst.length() + len)
  while self.len > 0 {
    let data = self.data
    let min = data.unsafe_get(0)
    let new_len = self.len - 1
    self.len = new_len
    if new_len > 0 {
      self.sift_down(0, data.unsafe_get(new_len))
    }
    dst.push(min)
  }
  self.data = UninitializedArray::make(self.cap)
}

///|
/// Returns elements in internal heap-array order as a fresh `Array[T]`.
pub fn[T] DaryHeap::to_array(self : DaryHeap[T]) -> Array[T] {
  let out : Array[T] = Array(capacity=self.len)
  self.append_to(out)
  out
}

///|
/// Returns a fresh `Array[T]` containing elements in ascending sorted order
/// without mutating `self`.
pub fn[T : Compare] DaryHeap::to_sorted_array(self : DaryHeap[T]) -> Array[T] {
  let len = self.len
  guard len > 0 else { [] }
  let copy : DaryHeap[T] = DaryHeap::empty_with_cap(len)
  let src = self.data
  let dst_data = copy.data
  for i in 0..<len {
    dst_data.unsafe_set(i, src.unsafe_get(i))
  }
  copy.len = len
  let out : Array[T] = Array(capacity=len)
  copy.drain_sorted_into(out)
  out
}

///|
pub impl[T] Default for DaryHeap[T] with fn default() {
  DaryHeap::empty_with_cap(0)
}

///|
/// Multiset equality independent of internal heap layout (compares sorted
/// element sequences).
pub impl[T : Compare] Eq for DaryHeap[T] with fn equal(self, other) {
  guard self.len == other.len else { false }
  self.to_sorted_array() == other.to_sorted_array()
}

///|
pub impl[T : @debug.Debug] @debug.Debug for DaryHeap[T] with fn to_repr(self) {
  @debug.Repr::opaque_("DaryHeap", Repr(self.to_array()))
}
