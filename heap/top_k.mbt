// SAFETY NOTE
// `TopK[T]` stores at most `cap = k` elements in flat `UninitializedArray[T]`
// backing storage `data[0..<len]` (`0 <= len <= cap <= HEAP_MAX_CAP`).
// - When `keep_largest == true`, `data[0..<len]` is a 4-ary min-heap so
//   `data[0]` is the smallest retained element (the admission threshold: a new
//   element enters iff `v > data[0]`).
// - When `keep_largest == false`, `data[0..<len]` is a 4-ary max-heap so
//   `data[0]` is the largest retained element (the admission threshold: a new
//   element enters iff `v < data[0]`).
// Specialized `sift_*_min` and `sift_*_max` helpers keep mode dispatch out of
// inner loops, and `offer_all` hoists `threshold = data[0]` into a register so
// rejected stream elements touch zero fields of `self`.

///|
/// A fixed-`K`, zero-allocation streaming top-K selector backed by a flat
/// 4-ary heap of capacity `k`.
///
/// Inspired by Python `heapq.nlargest` / `heapq.nsmallest`, Apache Lucene
/// `PriorityQueue`, and Go `Append`-into-dst:
/// - `TopK::largest(k)` retains the `k` largest elements using a 4-ary
///   min-heap so `peek_threshold()` is the minimum admitted value and
///   `to_sorted_array()` / `drain_sorted_into()` emit elements in descending
///   (largest-first) order.
/// - `TopK::smallest(k)` retains the `k` smallest elements using a 4-ary
///   max-heap so `peek_threshold()` is the maximum admitted value and
///   `to_sorted_array()` / `drain_sorted_into()` emit elements in ascending
///   (smallest-first) order.
/// - Once full, `offer(v)` and `offer_all(values)` reject out-of-threshold
///   items in a single comparison with zero heap writes and zero allocations,
///   and admit qualifying items via one fused `sift_down`.
///
/// # Example
/// ```mbt check
/// test {
///   let top = @heap.TopK::largest(3)
///   top.offer_all([10, 4, 25, 8, 19, 3, 42, 17])
///   assert_eq(top.peek_threshold(), Some(19))
///   assert_eq(top.to_sorted_array(), [42, 25, 19])
///
///   let bot = @heap.TopK::smallest_from(3, [10, 4, 25, 8, 19, 3, 42, 17])
///   assert_eq(bot.peek_threshold(), Some(8))
///   assert_eq(bot.to_sorted_array(), [3, 4, 8])
/// }
/// ```
pub struct TopK[T] {
  priv data : UninitializedArray[T]
  priv mut len : Int32
  priv cap : Int32
  priv keep_largest : Bool
}

///|
fn[T] TopK::make(k : Int32, keep_largest : Bool) -> TopK[T] {
  let cap = topk_clamp_k(k)
  { data: UninitializedArray::make(cap), len: 0, cap, keep_largest, }
}

///|
/// Creates an empty streaming selector retaining up to the `k` largest
/// elements (`k <= 0` creates a zero-capacity selector).
pub fn[T] TopK::largest(k : Int32) -> TopK[T] {
  TopK::make(k, true)
}

///|
/// Creates an empty streaming selector retaining up to the `k` smallest
/// elements (`k <= 0` creates a zero-capacity selector).
pub fn[T] TopK::smallest(k : Int32) -> TopK[T] {
  TopK::make(k, false)
}

///|
/// Hole-based 4-ary min-heap sift-up (`keep_largest == true`).
#inline
fn[T : Compare] TopK::sift_up_min(
  self : TopK[T],
  start_hole : Int32,
  item : T,
) -> Unit {
  let data = self.data
  let mut hole = start_hole
  while hole > 0 {
    let parent = (hole - 1) >> 2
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
/// Hole-based 4-ary max-heap sift-up (`keep_largest == false`).
#inline
fn[T : Compare] TopK::sift_up_max(
  self : TopK[T],
  start_hole : Int32,
  item : T,
) -> Unit {
  let data = self.data
  let mut hole = start_hole
  while hole > 0 {
    let parent = (hole - 1) >> 2
    let pv = data.unsafe_get(parent)
    if item > pv {
      data.unsafe_set(hole, pv)
      hole = parent
    } else {
      break
    }
  }
  data.unsafe_set(hole, item)
}

///|
/// Hole-based 4-ary min-heap sift-down with unrolled 4-way tournament.
fn[T : Compare] TopK::sift_down_min(
  self : TopK[T],
  start_hole : Int32,
  item : T,
) -> Unit {
  let data = self.data
  let len = self.len
  let last_full = len - 4
  let mut hole = start_hole
  while true {
    let first = (hole << 2) + 1
    if first > last_full {
      if first < len {
        let hi = dary4_child_end(first, len)
        let mut best_i = first
        let mut best_v = data.unsafe_get(first)
        for j = first + 1; j < hi; j = j + 1 {
          let vj = data.unsafe_get(j)
          if vj < best_v {
            best_i = j
            best_v = vj
          }
        }
        if best_v < item {
          data.unsafe_set(hole, best_v)
          hole = best_i
        }
      }
      break
    }
    let v0 = data.unsafe_get(first)
    let v1 = data.unsafe_get(first + 1)
    let v2 = data.unsafe_get(first + 2)
    let v3 = data.unsafe_get(first + 3)
    let mut best_i = first
    let mut best_v = v0
    if v1 < best_v {
      best_i = first + 1
      best_v = v1
    }
    let mut r_i = first + 2
    let mut r_v = v2
    if v3 < r_v {
      r_i = first + 3
      r_v = v3
    }
    if r_v < best_v {
      best_i = r_i
      best_v = r_v
    }
    if best_v < item {
      data.unsafe_set(hole, best_v)
      hole = best_i
    } else {
      break
    }
  }
  data.unsafe_set(hole, item)
}

///|
/// Hole-based 4-ary max-heap sift-down with unrolled 4-way tournament.
fn[T : Compare] TopK::sift_down_max(
  self : TopK[T],
  start_hole : Int32,
  item : T,
) -> Unit {
  let data = self.data
  let len = self.len
  let last_full = len - 4
  let mut hole = start_hole
  while true {
    let first = (hole << 2) + 1
    if first > last_full {
      if first < len {
        let hi = dary4_child_end(first, len)
        let mut best_i = first
        let mut best_v = data.unsafe_get(first)
        for j = first + 1; j < hi; j = j + 1 {
          let vj = data.unsafe_get(j)
          if vj > best_v {
            best_i = j
            best_v = vj
          }
        }
        if best_v > item {
          data.unsafe_set(hole, best_v)
          hole = best_i
        }
      }
      break
    }
    let v0 = data.unsafe_get(first)
    let v1 = data.unsafe_get(first + 1)
    let v2 = data.unsafe_get(first + 2)
    let v3 = data.unsafe_get(first + 3)
    let mut best_i = first
    let mut best_v = v0
    if v1 > best_v {
      best_i = first + 1
      best_v = v1
    }
    let mut r_i = first + 2
    let mut r_v = v2
    if v3 > r_v {
      r_i = first + 3
      r_v = v3
    }
    if r_v > best_v {
      best_i = r_i
      best_v = r_v
    }
    if best_v > item {
      data.unsafe_set(hole, best_v)
      hole = best_i
    } else {
      break
    }
  }
  data.unsafe_set(hole, item)
}

///|
fn[T : Compare] TopK::heapify_min(self : TopK[T]) -> Unit {
  let len = self.len
  guard len >= 2 else { return }
  let data = self.data
  for i = heap_last_parent(len); i >= 0; i = i - 1 {
    self.sift_down_min(i, data.unsafe_get(i))
  }
}

///|
fn[T : Compare] TopK::heapify_max(self : TopK[T]) -> Unit {
  let len = self.len
  guard len >= 2 else { return }
  let data = self.data
  for i = heap_last_parent(len); i >= 0; i = i - 1 {
    self.sift_down_max(i, data.unsafe_get(i))
  }
}

///|
/// Builds a `TopK` selector retaining the `k` largest elements from `values`
/// in `O(k + (n - k) log k)` worst-case (`O(n)` typical) time with `O(k)`
/// space.
pub fn[T : Compare] TopK::largest_from(
  k : Int32,
  values : ArrayView[T],
) -> TopK[T] {
  let selector : TopK[T] = TopK::make(k, true)
  selector.offer_all(values)
  selector
}

///|
/// Builds a `TopK` selector retaining the `k` smallest elements from `values`
/// in `O(k + (n - k) log k)` worst-case (`O(n)` typical) time with `O(k)`
/// space.
pub fn[T : Compare] TopK::smallest_from(
  k : Int32,
  values : ArrayView[T],
) -> TopK[T] {
  let selector : TopK[T] = TopK::make(k, false)
  selector.offer_all(values)
  selector
}

///|
/// Builds a `TopK` selector retaining the `k` largest elements from `iter`.
pub fn[T : Compare] TopK::largest_from_iter(
  k : Int32,
  iter : Iter[T],
) -> TopK[T] {
  let selector : TopK[T] = TopK::make(k, true)
  selector.offer_iter(iter)
  selector
}

///|
/// Builds a `TopK` selector retaining the `k` smallest elements from `iter`.
pub fn[T : Compare] TopK::smallest_from_iter(
  k : Int32,
  iter : Iter[T],
) -> TopK[T] {
  let selector : TopK[T] = TopK::make(k, false)
  selector.offer_iter(iter)
  selector
}

///|
/// Returns the number of elements currently retained (`0 <= length() <= capacity()`).
pub fn[T] TopK::length(self : TopK[T]) -> Int32 {
  self.len
}

///|
/// Returns the fixed maximum number of retained elements (`k`).
pub fn[T] TopK::capacity(self : TopK[T]) -> Int32 {
  self.cap
}

///|
/// Returns `true` when no elements are retained.
pub fn[T] TopK::is_empty(self : TopK[T]) -> Bool {
  self.len == 0
}

///|
/// Returns `true` when `length() == capacity()` (the admission threshold is
/// active).
pub fn[T] TopK::is_full(self : TopK[T]) -> Bool {
  self.len == self.cap
}

///|
/// Returns `true` when this selector retains the `k` largest elements, or
/// `false` when it retains the `k` smallest elements.
pub fn[T] TopK::is_largest(self : TopK[T]) -> Bool {
  self.keep_largest
}

///|
/// Returns the current admission threshold (`data[0]`), or `None` if empty.
///
/// For `TopK::largest(k)` this is the smallest element currently retained;
/// for `TopK::smallest(k)` this is the largest element currently retained.
pub fn[T] TopK::peek_threshold(self : TopK[T]) -> T? {
  guard self.len > 0 else { None }
  Some(self.data.unsafe_get(0))
}

///|
/// Offers a single element `value` to the selector in `O(1)` on rejection and
/// `O(log k)` on admission, with zero allocations.
///
/// Returns `true` if `value` was admitted into the Top-K set, or `false` if
/// `capacity() == 0` or `value` did not beat the current threshold.
pub fn[T : Compare] TopK::offer(self : TopK[T], value : T) -> Bool {
  let cap = self.cap
  let len = self.len
  if len < cap {
    self.len = topk_next_len(len, cap)
    if self.keep_largest {
      self.sift_up_min(len, value)
    } else {
      self.sift_up_max(len, value)
    }
    true
  } else if cap == 0 {
    false
  } else if self.keep_largest {
    if value > self.data.unsafe_get(0) {
      self.sift_down_min(0, value)
      true
    } else {
      false
    }
  } else if value < self.data.unsafe_get(0) {
    self.sift_down_max(0, value)
    true
  } else {
    false
  }
}

///|
/// Streams an entire slice `values` through the selector with zero allocations.
///
/// Uses Floyd's `O(k)` bottom-up `heapify` when filling an empty selector from
/// `>= k` items, and hoists the admission threshold into a local variable so
/// rejected elements avoid touching `self.data`.
pub fn[T : Compare] TopK::offer_all(
  self : TopK[T],
  values : ArrayView[T],
) -> Unit {
  let cap = self.cap
  let n = values.length()
  guard cap > 0 && n > 0 else { return }
  let data = self.data
  let mut i = 0
  if self.keep_largest {
    if self.len == 0 && n >= cap {
      while i < cap {
        data.unsafe_set(i, values.unsafe_get(i))
        i += 1
      }
      self.len = cap
      self.heapify_min()
    } else {
      while i < n && self.len < cap {
        let cur = self.len
        self.len = topk_next_len(cur, cap)
        self.sift_up_min(cur, values.unsafe_get(i))
        i += 1
      }
    }
    if i < n {
      let mut threshold = data.unsafe_get(0)
      while i < n {
        let v = values.unsafe_get(i)
        if v > threshold {
          self.sift_down_min(0, v)
          threshold = data.unsafe_get(0)
        }
        i += 1
      }
    }
  } else {
    if self.len == 0 && n >= cap {
      while i < cap {
        data.unsafe_set(i, values.unsafe_get(i))
        i += 1
      }
      self.len = cap
      self.heapify_max()
    } else {
      while i < n && self.len < cap {
        let cur = self.len
        self.len = topk_next_len(cur, cap)
        self.sift_up_max(cur, values.unsafe_get(i))
        i += 1
      }
    }
    if i < n {
      let mut threshold = data.unsafe_get(0)
      while i < n {
        let v = values.unsafe_get(i)
        if v < threshold {
          self.sift_down_max(0, v)
          threshold = data.unsafe_get(0)
        }
        i += 1
      }
    }
  }
}

///|
/// Streams every element from `iter` through the selector with zero allocations.
pub fn[T : Compare] TopK::offer_iter(self : TopK[T], iter : Iter[T]) -> Unit {
  let cap = self.cap
  guard cap > 0 else { return }
  let data = self.data
  if self.keep_largest {
    for v in iter {
      let len = self.len
      if len < cap {
        self.len = topk_next_len(len, cap)
        self.sift_up_min(len, v)
      } else if v > data.unsafe_get(0) {
        self.sift_down_min(0, v)
      }
    }
  } else {
    for v in iter {
      let len = self.len
      if len < cap {
        self.len = topk_next_len(len, cap)
        self.sift_up_max(len, v)
      } else if v < data.unsafe_get(0) {
        self.sift_down_max(0, v)
      }
    }
  }
}

///|
/// Merges retained elements from `other` into `self` using `self`'s mode and
/// capacity `k` (zero allocations for distinct selectors).
pub fn[T : Compare] TopK::merge(self : TopK[T], other : TopK[T]) -> Unit {
  let cap = self.cap
  let olen = other.len
  guard cap > 0 && olen > 0 else { return }
  if physical_equal(self, other) {
    let snapshot = self.to_array()
    self.offer_all(snapshot)
    return
  }
  let src = other.data
  let data = self.data
  let mut i = 0
  if self.keep_largest {
    while i < olen && self.len < cap {
      let cur = self.len
      self.len = topk_next_len(cur, cap)
      self.sift_up_min(cur, src.unsafe_get(i))
      i += 1
    }
    if i < olen {
      let mut threshold = data.unsafe_get(0)
      while i < olen {
        let v = src.unsafe_get(i)
        if v > threshold {
          self.sift_down_min(0, v)
          threshold = data.unsafe_get(0)
        }
        i += 1
      }
    }
  } else {
    while i < olen && self.len < cap {
      let cur = self.len
      self.len = topk_next_len(cur, cap)
      self.sift_up_max(cur, src.unsafe_get(i))
      i += 1
    }
    if i < olen {
      let mut threshold = data.unsafe_get(0)
      while i < olen {
        let v = src.unsafe_get(i)
        if v < threshold {
          self.sift_down_max(0, v)
          threshold = data.unsafe_get(0)
        }
        i += 1
      }
    }
  }
}

///|
/// Removes all retained elements while preserving capacity `k` and mode.
pub fn[T] TopK::clear(self : TopK[T]) -> Unit {
  self.len = 0
}

///|
/// Visits retained elements in internal heap-array order.
pub fn[T] TopK::each(self : TopK[T], f : (T) -> Unit raise?) -> Unit raise? {
  let data = self.data
  let len = self.len
  for i in 0..<len {
    f(data.unsafe_get(i))
  }
}

///|
/// Iterates over retained elements in internal heap-array order.
pub fn[T] TopK::iter(self : TopK[T]) -> Iter[T] {
  let mut i = 0
  Iter(
    fn() {
      guard i < self.len else { None }
      let v = self.data.unsafe_get(i)
      i += 1
      Some(v)
    },
    size_hint=self.len,
  )
}

///|
/// Appends retained elements in internal heap-array order into `dst` without
/// mutating `self`.
pub fn[T] TopK::append_to(self : TopK[T], dst : Array[T]) -> Unit {
  let len = self.len
  guard len > 0 else { return }
  dst.reserve_capacity(dst.length() + len)
  let data = self.data
  for i in 0..<len {
    dst.push(data.unsafe_get(i))
  }
}

///|
/// Drains retained elements in internal heap-array order into `dst`, leaving
/// `self` empty.
pub fn[T] TopK::drain_into(self : TopK[T], dst : Array[T]) -> Unit {
  let len = self.len
  guard len > 0 else { return }
  dst.reserve_capacity(dst.length() + len)
  let data = self.data
  for i in 0..<len {
    dst.push(data.unsafe_get(i))
  }
  self.len = 0
}

///|
/// Drains retained elements in best-to-worst sorted order into `dst`
/// (descending for `TopK::largest`, ascending for `TopK::smallest`), leaving
/// `self` empty with zero intermediate allocations.
pub fn[T : Compare] TopK::drain_sorted_into(
  self : TopK[T],
  dst : Array[T],
) -> Unit {
  let len = self.len
  guard len > 0 else { return }
  let base = dst.length()
  dst.reserve_capacity(base + len)
  let data = self.data
  if self.keep_largest {
    while self.len > 0 {
      let root = data.unsafe_get(0)
      let new_len = self.len - 1
      self.len = new_len
      if new_len > 0 {
        self.sift_down_min(0, data.unsafe_get(new_len))
      }
      dst.push(root)
    }
  } else {
    while self.len > 0 {
      let root = data.unsafe_get(0)
      let new_len = self.len - 1
      self.len = new_len
      if new_len > 0 {
        self.sift_down_max(0, data.unsafe_get(new_len))
      }
      dst.push(root)
    }
  }
  // Popping yields worst-to-best; reverse the appended slice in place to emit
  // best-to-worst (descending for `largest`, ascending for `smallest`).
  let mut lo = base
  let mut hi = base + len - 1
  while lo < hi {
    let tmp = dst.unsafe_get(lo)
    dst.unsafe_set(lo, dst.unsafe_get(hi))
    dst.unsafe_set(hi, tmp)
    lo += 1
    hi -= 1
  }
}

///|
/// Returns retained elements in internal heap-array order as a fresh `Array[T]`.
pub fn[T] TopK::to_array(self : TopK[T]) -> Array[T] {
  let out : Array[T] = Array(capacity=self.len)
  self.append_to(out)
  out
}

///|
/// Returns a fresh `Array[T]` containing retained elements in best-to-worst
/// sorted order (descending for `TopK::largest`, ascending for
/// `TopK::smallest`) without mutating `self`.
pub fn[T : Compare] TopK::to_sorted_array(self : TopK[T]) -> Array[T] {
  let len = self.len
  guard len > 0 else { [] }
  let copy : TopK[T] = TopK::make(len, self.keep_largest)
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
/// Compares two `TopK` selectors by mode (`is_largest`), fixed capacity `k`,
/// and retained sorted multiset.
pub impl[T : Compare] Eq for TopK[T] with fn equal(self, other) {
  guard self.keep_largest == other.keep_largest &&
    self.cap == other.cap &&
    self.len == other.len else {
    false
  }
  self.to_sorted_array() == other.to_sorted_array()
}

///|
pub impl[T : @debug.Debug] @debug.Debug for TopK[T] with fn to_repr(self) {
  @debug.Repr::opaque_("TopK", Repr(self.to_array()))
}
