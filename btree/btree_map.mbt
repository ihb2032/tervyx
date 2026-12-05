///|
/// Cache-friendly ordered map backed by a multi-way B-Tree (minimum degree 8,
/// up to 15 keys per contiguous node).
///
/// Inspired by Google Abseil `btree_map` and Rust `std::collections::BTreeMap`.
pub struct BTreeMap[K, V] {
  priv mut root : Node[K, V]?
  priv mut len : Int32
  priv mut height : Int32
}

///|
/// Creates an empty `BTreeMap`.
pub fn[K, V] BTreeMap::new() -> BTreeMap[K, V] {
  BTreeMap::{ root: None, len: 0, height: 0, }
}

///|
/// Creates a `BTreeMap` from an array of `(key, value)` pairs.
/// Never retains a reference to the caller's array.
pub fn[K : Compare, V] BTreeMap::from_array(
  entries : Array[(K, V)],
) -> BTreeMap[K, V] {
  let copied = entries.copy()
  let map = BTreeMap::new()
  for pair in copied {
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
  let map = BTreeMap::new()
  for pair in iter {
    let (k, v) = pair
    ignore(map.set(k, v))
  }
  map
}

///|
/// Returns the number of entries in this map.
pub fn[K, V] BTreeMap::length(self : BTreeMap[K, V]) -> Int32 {
  self.len
}

///|
/// Returns `true` if the map contains no entries.
pub fn[K, V] BTreeMap::is_empty(self : BTreeMap[K, V]) -> Bool {
  self.len == 0
}

///|
/// Returns `true` if `key` exists in the map.
pub fn[K : Compare, V] BTreeMap::contains(
  self : BTreeMap[K, V],
  key : K,
) -> Bool {
  self.get(key) is Some(_)
}

///|
/// Returns the value associated with `key`, or `None` if absent.
pub fn[K : Compare, V] BTreeMap::get(self : BTreeMap[K, V], key : K) -> V? {
  let mut cur = self.root
  while cur is Some(node) {
    let (found, idx) = node.search(key)
    if found {
      return Some(node.vals[idx])
    }
    if node.is_leaf() {
      return None
    }
    cur = Some(node.children[idx])
  }
  None
}

///|
/// Inserts or updates `(key, value)`, returning the previous value if `key`
/// already existed.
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
/// Removes `key` from the map and returns its value, or `None` if absent.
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
/// Returns the minimum `(key, value)` pair, or `None` if empty.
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
/// Returns the maximum `(key, value)` pair, or `None` if empty.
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
/// Removes and returns the minimum `(key, value)` pair, or `None` if empty.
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
/// Removes and returns the maximum `(key, value)` pair, or `None` if empty.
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
/// Removes all entries from the map.
pub fn[K, V] BTreeMap::clear(self : BTreeMap[K, V]) -> Unit {
  self.root = None
  self.len = 0
  self.height = 0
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

///|
fn[K, V] push_left_spine(
  stack : Array[(Node[K, V], Int32)],
  start : Node[K, V],
) -> Unit {
  let mut cur = start
  while true {
    stack.push((cur, 0))
    if cur.is_leaf() {
      break
    }
    cur = cur.children[0]
  }
}

///|
/// Lazily iterates over all `(key, value)` pairs in ascending key order using
/// O(log N) cursor stack space.
pub fn[K, V] BTreeMap::iter2(self : BTreeMap[K, V]) -> Iter2[K, V] {
  let stack : Array[(Node[K, V], Int32)] = Array(capacity=self.height)
  if self.root is Some(r) {
    push_left_spine(stack, r)
  }
  Iter2(
    Iter(fn() {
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
    }),
  )
}

///|
/// Lazily iterates over all `(key, value)` pairs with `lo <= key <= hi` in
/// ascending order using O(log N) seek and cursor space.
pub fn[K : Compare, V] BTreeMap::range(
  self : BTreeMap[K, V],
  lo : K,
  hi : K,
) -> Iter2[K, V] {
  let stack : Array[(Node[K, V], Int32)] = Array(capacity=self.height)
  if lo.compare(hi) <= 0 {
    let mut cur = self.root
    while cur is Some(node) {
      let (found, idx) = node.search(lo)
      if idx < node.keys.length() {
        stack.push((node, idx))
      }
      if found || node.is_leaf() {
        break
      }
      cur = Some(node.children[idx])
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
  self.iter2().iter().map(pair => pair.0)
}

///|
/// Iterates over all values in ascending key order.
pub fn[K, V] BTreeMap::values(self : BTreeMap[K, V]) -> Iter[V] {
  self.iter2().iter().map(pair => pair.1)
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

///|
pub impl[K : Eq, V : Eq] Eq for BTreeMap[K, V] with fn equal(self, other) {
  if self.len != other.len {
    return false
  }
  let it1 = self.iter2().iter()
  let it2 = other.iter2().iter()
  while true {
    match (it1.next(), it2.next()) {
      (Some((k1, v1)), Some((k2, v2))) =>
        if k1 != k2 || v1 != v2 {
          return false
        }
      _ => return true
    }
  }
  true
}
