// ── Types & Construction ──────────────────────────────────────────────

///|
/// Cache-friendly ordered map backed by a multi-way B-Tree (minimum degree 8,
/// storing 7 to 15 keys per contiguous non-root node).
///
/// Inspired by Google Abseil `btree_map` and Rust `std::collections::BTreeMap`.
///
/// # Example
/// ```mbt check
/// test {
///   let m = @btree.BTreeMap([(3, "c"), (1, "a"), (2, "b")])
///   debug_inspect(m, content="<BTreeMap: { 1: \"a\", 2: \"b\", 3: \"c\" }>")
///   debug_inspect(m.min(), content="Some((1, \"a\"))")
/// }
/// ```
pub struct BTreeMap[K, V] {
  priv mut root : Node[K, V]?
  priv mut len : Int32
  priv mut height : Int32
}

///|
fn[K, V] BTreeMap::empty() -> BTreeMap[K, V] {
  BTreeMap::{ root: None, len: 0, height: 0, }
}

///|
/// Creates a `BTreeMap` populated from `entries`. Duplicate keys keep the last
/// value in input order.
#alias(from_array)
pub fn[K : Compare, V] BTreeMap::BTreeMap(
  entries : ArrayView[(K, V)],
) -> BTreeMap[K, V] {
  let map : BTreeMap[K, V] = BTreeMap::empty()
  for pair in entries {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

///|
/// Creates a `BTreeMap` by collecting `(key, value)` pairs from `iter`.
pub fn[K : Compare, V] BTreeMap::from_iter(
  iter : Iter[(K, V)],
) -> BTreeMap[K, V] {
  let map : BTreeMap[K, V] = BTreeMap::empty()
  for pair in iter {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

// ── Inspection ────────────────────────────────────────────────────────

///|
/// Returns the number of entries in this map in `O(1)` time.
pub fn[K, V] BTreeMap::length(self : BTreeMap[K, V]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the map contains no entries.
pub fn[K, V] BTreeMap::is_empty(self : BTreeMap[K, V]) -> Bool {
  self.len == 0
}

// ── Lookup & Mutation ─────────────────────────────────────────────────

///|
/// Returns `true` if `key` exists in the map (`O(log n)`).
pub fn[K : Compare, V] BTreeMap::contains(
  self : BTreeMap[K, V],
  key : K,
) -> Bool {
  self.get(key) is Some(_)
}

///|
/// Returns the value associated with `key` in `O(log n)` time, or `None` if
/// absent.
pub fn[K : Compare, V] BTreeMap::get(self : BTreeMap[K, V], key : K) -> V? {
  guard self.root is Some(root) else { None }
  for node = root {
    let pos = node.search(key)
    if pos >= 0 {
      return Some(node.vals.unsafe_get(pos))
    }
    if node.is_leaf() {
      return None
    }
    continue node.children.unsafe_get(-(pos + 1))
  }
}

///|
/// Inserts or updates `(key, value)` in `O(log n)` time, returning the previous
/// value if `key` already existed.
pub fn[K : Compare, V] BTreeMap::set(
  self : BTreeMap[K, V],
  key : K,
  value : V,
) -> V? {
  match self.root {
    None => {
      let leaf = Node::new_leaf()
      leaf.keys.push(key)
      leaf.vals.push(value)
      self.root = Some(leaf)
      self.len = 1
      self.height = 1
      None
    }
    Some(root) =>
      match root.insert_rec(key, value) {
        Updated(prev) => Some(prev)
        Inserted => {
          self.len += 1
          None
        }
        Split(mk, mv, right) => {
          let new_root = Node::new_internal()
          new_root.keys.push(mk)
          new_root.vals.push(mv)
          new_root.children.push(root)
          new_root.children.push(right)
          self.root = Some(new_root)
          self.len += 1
          self.height += 1
          None
        }
      }
  }
}

///|
fn[K, V] BTreeMap::collapse_root_if_empty(
  self : BTreeMap[K, V],
  root : Node[K, V],
) -> Unit {
  if root.keys.is_empty() {
    if root.is_leaf() {
      self.root = None
      self.height = 0
    } else {
      self.root = Some(root.children[0])
      self.height -= 1
    }
  }
}

///|
/// Returns the existing value for `key`, or computes and inserts `init()` if
/// absent (`O(log n)`).
pub fn[K : Compare, V] BTreeMap::get_or_init(
  self : BTreeMap[K, V],
  key : K,
  init : () -> V raise?,
) -> V raise? {
  match self.get(key) {
    Some(v) => v
    None => {
      let val = init()
      ignore(self.set(key, val))
      val
    }
  }
}

///|
/// Atomically inspects, inserts, updates, or deletes `key` in a single `O(log n)`
/// tree traversal (inspired by OCaml Jane Street `Core` `Map.change`).
///
/// Calls `f(current_value)` once:
/// - `Some(v)` inserts or replaces the value in place.
/// - `None` removes the key (rebalancing along the return path) or is a no-op
///   when absent.
///
/// # Example
/// ```mbt check
/// test {
///   let m = @btree.BTreeMap([(1, 10), (2, 20)])
///   m.change(2, prev => prev.map(v => v + 5))
///   m.change(3, prev => Some(prev.unwrap_or(0) + 30))
///   m.change(1, _ => None)
///   debug_inspect(m, content="<BTreeMap: { 2: 25, 3: 30 }>")
/// }
/// ```
pub fn[K : Compare, V] BTreeMap::change(
  self : BTreeMap[K, V],
  key : K,
  f : (V?) -> V? raise?,
) -> Unit raise? {
  match self.root {
    None =>
      if f(None) is Some(val) {
        let leaf = Node::new_leaf()
        leaf.keys.push(key)
        leaf.vals.push(val)
        self.root = Some(leaf)
        self.len = 1
        self.height = 1
      }
    Some(root) =>
      match root.change_rec(key, f) {
        Unchanged => ()
        Inserted => self.len += 1
        Removed => {
          self.len -= 1
          self.collapse_root_if_empty(root)
        }
        Split(mk, mv, right) => {
          let new_root = Node::new_internal()
          new_root.keys.push(mk)
          new_root.vals.push(mv)
          new_root.children.push(root)
          new_root.children.push(right)
          self.root = Some(new_root)
          self.len += 1
          self.height += 1
        }
      }
  }
}

///|
/// Inserts or updates `key` in a single `O(log n)` tree traversal (inspired by
/// OCaml Jane Street `Core` `Map.update`).
pub fn[K : Compare, V] BTreeMap::update(
  self : BTreeMap[K, V],
  key : K,
  f : (V?) -> V raise?,
) -> Unit raise? {
  self.change(key, prev => Some(f(prev)))
}

///|
/// Removes `key` from the map in `O(log n)` time and returns its value, or
/// `None` if absent.
pub fn[K : Compare, V] BTreeMap::remove(self : BTreeMap[K, V], key : K) -> V? {
  match self.root {
    None => None
    Some(root) =>
      match root.remove_rec(key) {
        None => None
        Some(prev) => {
          self.len -= 1
          self.collapse_root_if_empty(root)
          Some(prev)
        }
      }
  }
}

///|
/// Returns the minimum `(key, value)` pair in `O(log n)` time, or `None` if
/// empty.
pub fn[K, V] BTreeMap::min(self : BTreeMap[K, V]) -> (K, V)? {
  let mut cur = self.root
  while cur is Some(node) {
    if node.is_leaf() {
      return Some((node.keys[0], node.vals[0]))
    }
    cur = Some(node.children[0])
  }
  None
}

///|
/// Returns the maximum `(key, value)` pair in `O(log n)` time, or `None` if
/// empty.
pub fn[K, V] BTreeMap::max(self : BTreeMap[K, V]) -> (K, V)? {
  let mut cur = self.root
  while cur is Some(node) {
    if node.is_leaf() {
      let last = node.keys.length() - 1
      return Some((node.keys[last], node.vals[last]))
    }
    cur = Some(node.children[node.children.length() - 1])
  }
  None
}

///|
/// Removes and returns the minimum `(key, value)` pair in `O(log n)` time, or
/// `None` if empty.
pub fn[K, V] BTreeMap::pop_min(self : BTreeMap[K, V]) -> (K, V)? {
  match self.root {
    None => None
    Some(root) => {
      let res = root.remove_min_rec()
      self.len -= 1
      self.collapse_root_if_empty(root)
      Some(res)
    }
  }
}

///|
/// Removes and returns the maximum `(key, value)` pair in `O(log n)` time, or
/// `None` if empty.
pub fn[K, V] BTreeMap::pop_max(self : BTreeMap[K, V]) -> (K, V)? {
  match self.root {
    None => None
    Some(root) => {
      let res = root.remove_max_rec()
      self.len -= 1
      self.collapse_root_if_empty(root)
      Some(res)
    }
  }
}

///|
/// Removes all entries from the map in `O(1)` time.
pub fn[K, V] BTreeMap::clear(self : BTreeMap[K, V]) -> Unit {
  self.root = None
  self.len = 0
  self.height = 0
}

///|
/// Removes every entry for which `pred(key, value)` returns `true` and appends
/// the removed `(key, value)` pairs in ascending order into `dst` (combining
/// Rust `extract_if` with Go-style caller-buffer reuse).
pub fn[K : Compare, V] BTreeMap::extract_if(
  self : BTreeMap[K, V],
  pred : (K, V) -> Bool raise?,
  dst : Array[(K, V)],
) -> Unit raise? {
  let start = dst.length()
  for k, v in self.iter2() {
    if pred(k, v) {
      dst.push((k, v))
    }
  }
  for i in start..<dst.length() {
    ignore(self.remove(dst[i].0))
  }
}

///|
/// Retains only entries for which `pred(key, value)` returns `true`.
pub fn[K : Compare, V] BTreeMap::retain(
  self : BTreeMap[K, V],
  pred : (K, V) -> Bool raise?,
) -> Unit raise? {
  let to_remove : Array[K] = []
  for k, v in self.iter2() {
    if !pred(k, v) {
      to_remove.push(k)
    }
  }
  for k in to_remove {
    ignore(self.remove(k))
  }
}

// ── Iteration & Conversion ────────────────────────────────────────────

///|
fn[K, V] push_left_spine(
  stack : Array[(Node[K, V], Int32)],
  start : Node[K, V],
) -> Unit {
  for cur = start {
    stack.push((cur, 0))
    if cur.is_leaf() {
      break
    }
    continue cur.children[0]
  }
}

///|
/// Lazily iterates over all `(key, value)` pairs in ascending key order using
/// `O(log n)` cursor stack space.
pub fn[K, V] BTreeMap::iter(self : BTreeMap[K, V]) -> Iter[(K, V)] {
  let stack : Array[(Node[K, V], Int32)] = Array(capacity=self.height)
  if self.root is Some(r) {
    push_left_spine(stack, r)
  }
  Iter(
    fn() {
      while stack.pop() is Some((node, idx)) {
        if idx < node.keys.length() {
          let pair = (node.keys[idx], node.vals[idx])
          if idx + 1 < node.keys.length() || !node.is_leaf() {
            stack.push((node, idx + 1))
          }
          if !node.is_leaf() {
            push_left_spine(stack, node.children[idx + 1])
          }
          return Some(pair)
        }
      }
      None
    },
    size_hint=self.len,
  )
}

///|
/// Lazily iterates over all `(key, value)` pairs as a two-element iterator in
/// ascending key order.
pub fn[K, V] BTreeMap::iter2(self : BTreeMap[K, V]) -> Iter2[K, V] {
  Iter2(self.iter())
}

///|
/// Lazily iterates over all `(key, value)` pairs with `lo <= key <= hi` in
/// ascending order using `O(log n)` seek and cursor space.
pub fn[K : Compare, V] BTreeMap::range(
  self : BTreeMap[K, V],
  lo : K,
  hi : K,
) -> Iter2[K, V] {
  let stack : Array[(Node[K, V], Int32)] = Array(capacity=self.height)
  if lo.compare(hi) <= 0 && self.root is Some(root) {
    for node = root {
      let pos = node.search(lo)
      let idx = if pos >= 0 { pos } else { -(pos + 1) }
      if idx < node.keys.length() {
        stack.push((node, idx))
      }
      if pos >= 0 || node.is_leaf() {
        break
      }
      continue node.children.unsafe_get(idx)
    }
  }
  Iter2(
    Iter(fn() {
      while stack.pop() is Some((node, idx)) {
        if idx < node.keys.length() {
          let k = node.keys[idx]
          if k.compare(hi) > 0 {
            stack.clear()
            return None
          }
          let pair = (k, node.vals[idx])
          if idx + 1 < node.keys.length() || !node.is_leaf() {
            stack.push((node, idx + 1))
          }
          if !node.is_leaf() {
            push_left_spine(stack, node.children[idx + 1])
          }
          return Some(pair)
        }
      }
      None
    }),
  )
}

///|
/// Iterates over all keys in ascending order.
pub fn[K, V] BTreeMap::keys(self : BTreeMap[K, V]) -> Iter[K] {
  self.iter().map(pair => pair.0)
}

///|
/// Iterates over all values in ascending key order.
pub fn[K, V] BTreeMap::values(self : BTreeMap[K, V]) -> Iter[V] {
  self.iter().map(pair => pair.1)
}

///|
/// Appends all `(key, value)` pairs with `lo <= key <= hi` in ascending order
/// into `dst` (Go-style caller-buffer reuse).
pub fn[K : Compare, V] BTreeMap::range_into(
  self : BTreeMap[K, V],
  lo : K,
  hi : K,
  dst : Array[(K, V)],
) -> Unit {
  for k, v in self.range(lo, hi) {
    dst.push((k, v))
  }
}

///|
/// Appends all `(key, value)` pairs in ascending key order into `dst`
/// (Go-style caller-buffer reuse).
pub fn[K, V] BTreeMap::append_to(
  self : BTreeMap[K, V],
  dst : Array[(K, V)],
) -> Unit {
  for k, v in self.iter2() {
    dst.push((k, v))
  }
}

///|
/// Collects all `(key, value)` pairs in ascending key order into an `Array`.
pub fn[K, V] BTreeMap::to_array(self : BTreeMap[K, V]) -> Array[(K, V)] {
  let out : Array[(K, V)] = Array(capacity=self.len)
  for k, v in self.iter2() {
    out.push((k, v))
  }
  out
}

// ── Trait Implementations ─────────────────────────────────────────────

///|
pub impl[K, V] Default for BTreeMap[K, V] with fn default() {
  BTreeMap::empty()
}

///|
pub impl[K : Eq, V : Eq] Eq for BTreeMap[K, V] with fn equal(self, other) {
  guard self.len == other.len else { false }
  let it1 = self.iter()
  let it2 = other.iter()
  for ;; {
    match (it1.next(), it2.next()) {
      (Some((k1, v1)), Some((k2, v2))) =>
        if k1 != k2 || v1 != v2 {
          break false
        }
      _ => break true
    }
  }
}

///|
pub impl[K : @debug.Debug, V : @debug.Debug] @debug.Debug for BTreeMap[K, V] with fn to_repr(
  self,
) {
  @debug.Repr::opaque_(
    "BTreeMap",
    @debug.Repr::map([ for k, v in self.iter2() => (Repr(k), Repr(v)) ]),
  )
}
