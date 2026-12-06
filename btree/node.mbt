// ── B-Tree Node Parameters & Layout ───────────────────────────────────

///|
const MIN_KEYS : Int32 = 7

///|
const MAX_KEYS : Int32 = 15

///|
priv struct Node[K, V] {
  keys : Array[K]
  vals : Array[V]
  children : Array[Node[K, V]]
}

///|
priv enum InsertRes[K, V] {
  Updated(V)
  Inserted
  Split(K, V, Node[K, V])
}

///|
priv enum ChangeRes[K, V] {
  Unchanged
  Inserted
  Removed
  Split(K, V, Node[K, V])
}

///|
fn[K, V] Node::new_leaf() -> Node[K, V] {
  Node::{
    keys: Array(capacity=MAX_KEYS + 1),
    vals: Array(capacity=MAX_KEYS + 1),
    children: [],
  }
}

///|
fn[K, V] Node::new_internal() -> Node[K, V] {
  Node::{
    keys: Array(capacity=MAX_KEYS + 1),
    vals: Array(capacity=MAX_KEYS + 1),
    children: Array(capacity=MAX_KEYS + 2),
  }
}

///|
fn[K, V] Node::is_leaf(self : Node[K, V]) -> Bool {
  self.children.is_empty()
}

// ── Node Search, Split & Rebalance ────────────────────────────────────

///|
/// Binary searches `self.keys` for `key` with zero tuple allocation (matching
/// Java `Arrays.binarySearch` / C# `Array.BinarySearch`).
/// Returns `index >= 0` when `keys[index] == key`, or `-(slot + 1) < 0` where
/// `slot` is the insertion/child index.
fn[K : Compare, V] Node::search(self : Node[K, V], key : K) -> Int32 {
  let keys = self.keys
  for lo = 0, hi = keys.length(); lo < hi; {
    let mid = lo + ((hi - lo) >> 1)
    let cmp = keys.unsafe_get(mid).compare(key)
    if cmp < 0 {
      continue mid + 1, hi
    } else if cmp > 0 {
      continue lo, mid
    } else {
      break mid
    }
  } nobreak {
    -(lo + 1)
  }
}

///|
/// Splits an overfull node (`keys.length() == MAX_KEYS + 1 == 16`) around
/// median index `MIN_KEYS` (`7`): left retains `0..<7` (7 keys), median `7` is
/// promoted, and the new right sibling receives `8..<16` (8 keys).
fn[K, V] Node::split_overfull(self : Node[K, V]) -> (K, V, Node[K, V]) {
  let (mid, _right_count) = @btree_proof.btree_split_counts(MIN_KEYS, MAX_KEYS)
  let med_k = self.keys[mid]
  let med_v = self.vals[mid]
  let right = if self.is_leaf() {
    Node::new_leaf()
  } else {
    Node::new_internal()
  }
  let total = self.keys.length()
  for i in (mid + 1)..<total {
    right.keys.push(self.keys[i])
    right.vals.push(self.vals[i])
  }
  self.keys.truncate(mid)
  self.vals.truncate(mid)
  if !self.is_leaf() {
    let ctotal = self.children.length()
    for i in (mid + 1)..<ctotal {
      right.children.push(self.children[i])
    }
    self.children.truncate(mid + 1)
  }
  (med_k, med_v, right)
}

///|
fn[K : Compare, V] Node::insert_rec(
  self : Node[K, V],
  key : K,
  val : V,
) -> InsertRes[K, V] {
  let pos = self.search(key)
  if pos >= 0 {
    let prev = self.vals.unsafe_get(pos)
    self.vals.unsafe_set(pos, val)
    return Updated(prev)
  }
  let idx = -(pos + 1)
  if self.is_leaf() {
    if idx == self.keys.length() {
      self.keys.push(key)
      self.vals.push(val)
    } else {
      self.keys.insert(idx, key)
      self.vals.insert(idx, val)
    }
    if self.keys.length() > MAX_KEYS {
      let (mk, mv, right) = self.split_overfull()
      Split(mk, mv, right)
    } else {
      Inserted
    }
  } else {
    match self.children.unsafe_get(idx).insert_rec(key, val) {
      Updated(prev) => Updated(prev)
      Inserted => Inserted
      Split(mk, mv, right) => {
        if idx == self.keys.length() {
          self.keys.push(mk)
          self.vals.push(mv)
          self.children.push(right)
        } else {
          self.keys.insert(idx, mk)
          self.vals.insert(idx, mv)
          self.children.insert(idx + 1, right)
        }
        if self.keys.length() > MAX_KEYS {
          let (pmk, pmv, pright) = self.split_overfull()
          Split(pmk, pmv, pright)
        } else {
          Inserted
        }
      }
    }
  }
}

///|
/// Rebalances `self.children[idx]` if it has fewer than `MIN_KEYS` keys by
/// borrowing from an adjacent sibling or merging with a sibling.
fn[K, V] Node::fix_underflow(self : Node[K, V], idx : Int32) -> Unit {
  let child = self.children[idx]
  guard child.keys.length() < MIN_KEYS else { () }
  // 1) Try borrowing the last key from the left sibling.
  if idx > 0 && self.children[idx - 1].keys.length() > MIN_KEYS {
    let left = self.children[idx - 1]
    child.keys.insert(0, self.keys[idx - 1])
    child.vals.insert(0, self.vals[idx - 1])
    if left.keys.pop() is Some(lk) && left.vals.pop() is Some(lv) {
      self.keys[idx - 1] = lk
      self.vals[idx - 1] = lv
    }
    if !left.is_leaf() && left.children.pop() is Some(lc) {
      child.children.insert(0, lc)
    }
    return
  }
  // 2) Try borrowing the first key from the right sibling.
  if idx + 1 < self.children.length() &&
    self.children[idx + 1].keys.length() > MIN_KEYS {
    let right = self.children[idx + 1]
    child.keys.push(self.keys[idx])
    child.vals.push(self.vals[idx])
    self.keys[idx] = right.keys.remove(0)
    self.vals[idx] = right.vals.remove(0)
    if !right.is_leaf() {
      child.children.push(right.children.remove(0))
    }
    return
  }
  // 3) Merge with left sibling if available, otherwise merge right sibling into child.
  if idx > 0 {
    let left = self.children[idx - 1]
    let sep_k = self.keys.remove(idx - 1)
    let sep_v = self.vals.remove(idx - 1)
    ignore(self.children.remove(idx))
    left.keys.push(sep_k)
    left.vals.push(sep_v)
    for i in 0..<child.keys.length() {
      left.keys.push(child.keys[i])
      left.vals.push(child.vals[i])
    }
    for c in child.children {
      left.children.push(c)
    }
  } else {
    let right = self.children.remove(1)
    let sep_k = self.keys.remove(0)
    let sep_v = self.vals.remove(0)
    child.keys.push(sep_k)
    child.vals.push(sep_v)
    for i in 0..<right.keys.length() {
      child.keys.push(right.keys[i])
      child.vals.push(right.vals[i])
    }
    for c in right.children {
      child.children.push(c)
    }
  }
}

///|
fn[K, V] Node::remove_min_rec(self : Node[K, V]) -> (K, V) {
  if self.is_leaf() {
    (self.keys.remove(0), self.vals.remove(0))
  } else {
    let res = self.children[0].remove_min_rec()
    self.fix_underflow(0)
    res
  }
}

///|
fn[K, V] Node::remove_max_rec(self : Node[K, V]) -> (K, V) {
  if self.is_leaf() {
    let last = self.keys.length() - 1
    (self.keys.remove(last), self.vals.remove(last))
  } else {
    let last_c = self.children.length() - 1
    let res = self.children[last_c].remove_max_rec()
    self.fix_underflow(last_c)
    res
  }
}

///|
fn[K : Compare, V] Node::remove_rec(self : Node[K, V], key : K) -> V? {
  let pos = self.search(key)
  if self.is_leaf() {
    if pos >= 0 {
      ignore(self.keys.remove(pos))
      Some(self.vals.remove(pos))
    } else {
      None
    }
  } else if pos >= 0 {
    let prev = self.vals[pos]
    let (sk, sv) = self.children[pos + 1].remove_min_rec()
    self.keys[pos] = sk
    self.vals[pos] = sv
    self.fix_underflow(pos + 1)
    Some(prev)
  } else {
    let idx = -(pos + 1)
    let res = self.children[idx].remove_rec(key)
    if res is Some(_) {
      self.fix_underflow(idx)
    }
    res
  }
}

///|
fn[K : Compare, V] Node::change_rec(
  self : Node[K, V],
  key : K,
  f : (V?) -> V? raise?,
) -> ChangeRes[K, V] raise? {
  let pos = self.search(key)
  if pos >= 0 {
    match f(Some(self.vals[pos])) {
      Some(nv) => {
        self.vals[pos] = nv
        Unchanged
      }
      None =>
        if self.is_leaf() {
          ignore(self.keys.remove(pos))
          ignore(self.vals.remove(pos))
          Removed
        } else {
          let (sk, sv) = self.children[pos + 1].remove_min_rec()
          self.keys[pos] = sk
          self.vals[pos] = sv
          self.fix_underflow(pos + 1)
          Removed
        }
    }
  } else {
    let idx = -(pos + 1)
    if self.is_leaf() {
      match f(None) {
        None => Unchanged
        Some(nv) => {
          self.keys.insert(idx, key)
          self.vals.insert(idx, nv)
          if self.keys.length() > MAX_KEYS {
            let (mk, mv, right) = self.split_overfull()
            Split(mk, mv, right)
          } else {
            Inserted
          }
        }
      }
    } else {
      match self.children[idx].change_rec(key, f) {
        Unchanged => Unchanged
        Inserted => Inserted
        Removed => {
          self.fix_underflow(idx)
          Removed
        }
        Split(mk, mv, right) => {
          self.keys.insert(idx, mk)
          self.vals.insert(idx, mv)
          self.children.insert(idx + 1, right)
          if self.keys.length() > MAX_KEYS {
            let (pmk, pmv, pright) = self.split_overfull()
            Split(pmk, pmv, pright)
          } else {
            Inserted
          }
        }
      }
    }
  }
}
