// SAFETY NOTE
// Every `Node` allocates `keys` and `vals` with fixed length `NODE_CAP` (16),
// leaving one spare slot so an insertion can push `len` to 16 immediately
// before `split_overfull` splits it back into 7 + 8 keys. Internal nodes
// allocate `children` with fixed length `CHILDREN_CAP` (17), storing `len + 1`
// live children (`0..=len`). Leaf nodes store an empty `children` array (`[]`).
// Every `unsafe_get` / `unsafe_set` operates within these capacity bounds.

///|
const MIN_KEYS : Int32 = 7

///|
const MAX_KEYS : Int32 = 15

///|
const NODE_CAP : Int32 = 16

///|
const CHILDREN_CAP : Int32 = 17

///|
#unsafe_cycle_free
priv struct Node[K, V] {
  keys : FixedArray[K]
  vals : FixedArray[V]
  children : FixedArray[Node[K, V]]
  mut len : Int32
}

///|
priv struct SplitNode[K, V] {
  mut key : K
  mut val : V
  mut right : Node[K, V]
}

///|
fn[K, V] Node::new_leaf_with(k : K, v : V) -> Node[K, V] {
  {
    keys: FixedArray::make(NODE_CAP, k),
    vals: FixedArray::make(NODE_CAP, v),
    children: [],
    len: 1,
  }
}

///|
fn[K, V] Node::new_internal_with(
  k : K,
  v : V,
  left : Node[K, V],
  right : Node[K, V],
) -> Node[K, V] {
  let children = FixedArray::make(CHILDREN_CAP, left)
  children.unsafe_set(1, right)
  {
    keys: FixedArray::make(NODE_CAP, k),
    vals: FixedArray::make(NODE_CAP, v),
    children,
    len: 1,
  }
}

///|
#inline
fn[K, V] Node::is_leaf(self : Node[K, V]) -> Bool {
  self.children.length() == 0
}

///|
/// Formally verified unrolled branchless-friendly radix-2 binary search over
/// sorted node keys `keys[0..<len]` (`0 <= len <= 15`, zero loops, zero
/// integer divisions, single `<` comparison per step).
///
/// Returns `index >= 0` when `keys[index].compare(key) == 0`, or
/// `-(slot + 1) < 0` where `slot` is the exact insertion/child routing index.
fn[K : Compare] search_keys(
  keys : FixedArray[K],
  len : Int32,
  key : K,
) -> Int32 where {
  proof_require: keys_sorted(keys, len) && len <= MAX_KEYS,
  proof_ensure: res => bsearch_post(keys, len, key, res),
} {
  let lo0 = if 8 <= len && keys.unsafe_get(7) < key { 8 } else { 0 }
  let lo1 = if lo0 + 4 <= len && keys.unsafe_get(lo0 + 3) < key {
    lo0 + 4
  } else {
    lo0
  }
  let lo2 = if lo1 + 2 <= len && keys.unsafe_get(lo1 + 1) < key {
    lo1 + 2
  } else {
    lo1
  }
  let lo = if lo2 < len && keys.unsafe_get(lo2) < key { lo2 + 1 } else { lo2 }
  if lo < len && keys.unsafe_get(lo) == key {
    lo
  } else {
    -(lo + 1)
  }
}

///|
fn[K : Compare, V] Node::get_rec(self : Node[K, V], key : K) -> V? {
  let pos = search_keys(self.keys, self.len, key)
  if pos >= 0 {
    return Some(self.vals.unsafe_get(pos))
  }
  if self.children.length() == 0 {
    return None
  }
  self.children.unsafe_get(-(pos + 1)).get_rec(key)
}

///|
fn[K, V] Node::each_rec(
  self : Node[K, V],
  f : (K, V) -> Unit raise?,
) -> Unit raise? {
  let len = self.len
  if self.is_leaf() {
    for i in 0..<len {
      f(self.keys.unsafe_get(i), self.vals.unsafe_get(i))
    }
  } else {
    for i in 0..<len {
      self.children.unsafe_get(i).each_rec(f)
      f(self.keys.unsafe_get(i), self.vals.unsafe_get(i))
    }
    self.children.unsafe_get(len).each_rec(f)
  }
}

///|
fn[K, V] Node::insert_kv_at(
  self : Node[K, V],
  idx : Int32,
  k : K,
  v : V,
) -> Unit {
  let n = self.len
  for i = n; i > idx; i = i - 1 {
    self.keys.unsafe_set(i, self.keys.unsafe_get(i - 1))
    self.vals.unsafe_set(i, self.vals.unsafe_get(i - 1))
  }
  self.keys.unsafe_set(idx, k)
  self.vals.unsafe_set(idx, v)
  self.len = n + 1
}

///|
#inline
fn[K, V] Node::insert_child_at(
  self : Node[K, V],
  idx : Int32,
  child : Node[K, V],
  child_count : Int32,
) -> Unit {
  for i = child_count; i > idx; i = i - 1 {
    self.children.unsafe_set(i, self.children.unsafe_get(i - 1))
  }
  self.children.unsafe_set(idx, child)
}

///|
fn[K, V] Node::remove_kv_at(self : Node[K, V], idx : Int32) -> (K, V) {
  let k = self.keys.unsafe_get(idx)
  let v = self.vals.unsafe_get(idx)
  let new_len = self.len - 1
  for i in idx..<new_len {
    self.keys.unsafe_set(i, self.keys.unsafe_get(i + 1))
    self.vals.unsafe_set(i, self.vals.unsafe_get(i + 1))
  }
  self.len = new_len
  if new_len > 0 {
    // Overwrite vacated slot with a live entry so removed references stay GC-eligible.
    self.keys.unsafe_set(new_len, self.keys.unsafe_get(0))
    self.vals.unsafe_set(new_len, self.vals.unsafe_get(0))
  }
  (k, v)
}

///|
fn[K, V] Node::remove_child_at(
  self : Node[K, V],
  idx : Int32,
  old_child_count : Int32,
) -> Node[K, V] {
  let removed = self.children.unsafe_get(idx)
  let new_count = old_child_count - 1
  for i in idx..<new_count {
    self.children.unsafe_set(i, self.children.unsafe_get(i + 1))
  }
  self.children.unsafe_set(new_count, self.children.unsafe_get(0))
  removed
}

///|
/// Splits an overfull node (`len == MAX_KEYS + 1 == 16`) around median index
/// `MIN_KEYS` (`7`): left retains `0..<7` (7 keys), median `7` is promoted,
/// and the new right sibling receives `8..<16` (8 keys).
#inline(never)
fn[K, V] Node::split_build_right(self : Node[K, V]) -> (K, V, Node[K, V]) {
  let mid = MIN_KEYS
  let right_count = MAX_KEYS - MIN_KEYS
  let med_k = self.keys.unsafe_get(mid)
  let med_v = self.vals.unsafe_get(mid)
  let right_keys = FixedArray::make(NODE_CAP, self.keys.unsafe_get(mid + 1))
  let right_vals = FixedArray::make(NODE_CAP, self.vals.unsafe_get(mid + 1))
  for i in 1..<right_count {
    right_keys.unsafe_set(i, self.keys.unsafe_get(mid + 1 + i))
    right_vals.unsafe_set(i, self.vals.unsafe_get(mid + 1 + i))
  }
  let right_children : FixedArray[Node[K, V]] = if self.is_leaf() {
    []
  } else {
    let rc = FixedArray::make(CHILDREN_CAP, self.children.unsafe_get(mid + 1))
    for i in 1..<=right_count {
      rc.unsafe_set(i, self.children.unsafe_get(mid + 1 + i))
    }
    let live_c = self.children.unsafe_get(0)
    for i in (mid + 1)..<=self.len {
      self.children.unsafe_set(i, live_c)
    }
    rc
  }
  let live_k = self.keys.unsafe_get(0)
  let live_v = self.vals.unsafe_get(0)
  for i in mid..<self.len {
    self.keys.unsafe_set(i, live_k)
    self.vals.unsafe_set(i, live_v)
  }
  self.len = mid
  let right = Node::{
    keys: right_keys,
    vals: right_vals,
    children: right_children,
    len: right_count,
  }
  (med_k, med_v, right)
}

///|
#inline
fn[K, V] Node::split_overfull_into(
  self : Node[K, V],
  out : SplitNode[K, V],
) -> Unit {
  let (key, val, right) = self.split_build_right()
  out.key = key
  out.val = val
  out.right = right
}

///|
fn[K : Compare, V] Node::insert_rec(
  self : Node[K, V],
  map : BTreeMap[K, V],
  key : K,
  val : V,
) -> V? {
  let pos = search_keys(self.keys, self.len, key)
  if pos >= 0 {
    let prev = self.vals.unsafe_get(pos)
    self.vals.unsafe_set(pos, val)
    return Some(prev)
  }
  let idx = -(pos + 1)
  if self.is_leaf() {
    self.insert_kv_at(idx, key, val)
    map.len += 1
    if self.len > MAX_KEYS {
      let (sk, sv, right) = self.split_build_right()
      map.pending_split = Some({ key: sk, val: sv, right, })
    }
    None
  } else {
    let prev = self.children.unsafe_get(idx).insert_rec(map, key, val)
    if map.pending_split is Some(sp) {
      let old_children = self.len + 1
      self.insert_kv_at(idx, sp.key, sp.val)
      self.insert_child_at(idx + 1, sp.right, old_children)
      if self.len > MAX_KEYS {
        self.split_overfull_into(sp)
      } else {
        map.pending_split = None
      }
    }
    prev
  }
}

///|
/// Rebalances `self.children[idx]` if it has fewer than `MIN_KEYS` keys by
/// borrowing from an adjacent sibling or merging with a sibling.
fn[K, V] Node::fix_underflow(self : Node[K, V], idx : Int32) -> Unit {
  let child = self.children.unsafe_get(idx)
  guard child.len < MIN_KEYS else { () }
  // 1) Try borrowing the last key from the left sibling.
  if idx > 0 && self.children.unsafe_get(idx - 1).len > MIN_KEYS {
    let left = self.children.unsafe_get(idx - 1)
    let old_child_children = child.len + 1
    child.insert_kv_at(
      0,
      self.keys.unsafe_get(idx - 1),
      self.vals.unsafe_get(idx - 1),
    )
    let left_old_children = left.len + 1
    let (lk, lv) = left.remove_kv_at(left.len - 1)
    self.keys.unsafe_set(idx - 1, lk)
    self.vals.unsafe_set(idx - 1, lv)
    if !left.is_leaf() {
      let lc = left.remove_child_at(left_old_children - 1, left_old_children)
      child.insert_child_at(0, lc, old_child_children)
    }
    return
  }
  // 2) Try borrowing the first key from the right sibling.
  if idx < self.len && self.children.unsafe_get(idx + 1).len > MIN_KEYS {
    let right = self.children.unsafe_get(idx + 1)
    let child_old_children = child.len + 1
    child.insert_kv_at(
      child.len,
      self.keys.unsafe_get(idx),
      self.vals.unsafe_get(idx),
    )
    let right_old_children = right.len + 1
    let (rk, rv) = right.remove_kv_at(0)
    self.keys.unsafe_set(idx, rk)
    self.vals.unsafe_set(idx, rv)
    if !right.is_leaf() {
      let rc = right.remove_child_at(0, right_old_children)
      child.children.unsafe_set(child_old_children, rc)
    }
    return
  }
  // 3) Merge with left sibling if available, otherwise merge right sibling into child.
  if idx > 0 {
    let left = self.children.unsafe_get(idx - 1)
    let old_parent_children = self.len + 1
    let (sep_k, sep_v) = self.remove_kv_at(idx - 1)
    ignore(self.remove_child_at(idx, old_parent_children))
    let left_base = left.len
    left.keys.unsafe_set(left_base, sep_k)
    left.vals.unsafe_set(left_base, sep_v)
    let mut dst = left_base + 1
    for i in 0..<child.len {
      left.keys.unsafe_set(dst, child.keys.unsafe_get(i))
      left.vals.unsafe_set(dst, child.vals.unsafe_get(i))
      dst += 1
    }
    if !child.is_leaf() {
      let mut cdst = left_base + 1
      for i in 0..<=child.len {
        left.children.unsafe_set(cdst, child.children.unsafe_get(i))
        cdst += 1
      }
    }
    left.len = dst
  } else {
    let old_parent_children = self.len + 1
    let right = self.remove_child_at(1, old_parent_children)
    let (sep_k, sep_v) = self.remove_kv_at(0)
    let child_base = child.len
    child.keys.unsafe_set(child_base, sep_k)
    child.vals.unsafe_set(child_base, sep_v)
    let mut dst = child_base + 1
    for i in 0..<right.len {
      child.keys.unsafe_set(dst, right.keys.unsafe_get(i))
      child.vals.unsafe_set(dst, right.vals.unsafe_get(i))
      dst += 1
    }
    if !right.is_leaf() {
      let mut cdst = child_base + 1
      for i in 0..<=right.len {
        child.children.unsafe_set(cdst, right.children.unsafe_get(i))
        cdst += 1
      }
    }
    child.len = dst
  }
}

///|
fn[K, V] Node::remove_min_rec(self : Node[K, V]) -> (K, V) {
  if self.is_leaf() {
    self.remove_kv_at(0)
  } else {
    let res = self.children.unsafe_get(0).remove_min_rec()
    self.fix_underflow(0)
    res
  }
}

///|
fn[K, V] Node::remove_max_rec(self : Node[K, V]) -> (K, V) {
  if self.is_leaf() {
    self.remove_kv_at(self.len - 1)
  } else {
    let last_c = self.len
    let res = self.children.unsafe_get(last_c).remove_max_rec()
    self.fix_underflow(last_c)
    res
  }
}

///|
fn[K : Compare, V] Node::remove_rec(self : Node[K, V], key : K) -> V? {
  let pos = search_keys(self.keys, self.len, key)
  if self.is_leaf() {
    if pos >= 0 {
      let (_, v) = self.remove_kv_at(pos)
      Some(v)
    } else {
      None
    }
  } else if pos >= 0 {
    let prev = self.vals.unsafe_get(pos)
    let (sk, sv) = self.children.unsafe_get(pos + 1).remove_min_rec()
    self.keys.unsafe_set(pos, sk)
    self.vals.unsafe_set(pos, sv)
    self.fix_underflow(pos + 1)
    Some(prev)
  } else {
    let idx = -(pos + 1)
    let res = self.children.unsafe_get(idx).remove_rec(key)
    if res is Some(_) {
      self.fix_underflow(idx)
    }
    res
  }
}

///|
fn[K : Compare, V] Node::change_rec(
  self : Node[K, V],
  map : BTreeMap[K, V],
  key : K,
  f : (V?) -> V? raise?,
) -> Bool raise? {
  let pos = search_keys(self.keys, self.len, key)
  if pos >= 0 {
    match f(Some(self.vals.unsafe_get(pos))) {
      Some(nv) => {
        self.vals.unsafe_set(pos, nv)
        false
      }
      None => {
        if self.is_leaf() {
          ignore(self.remove_kv_at(pos))
        } else {
          let (sk, sv) = self.children.unsafe_get(pos + 1).remove_min_rec()
          self.keys.unsafe_set(pos, sk)
          self.vals.unsafe_set(pos, sv)
          self.fix_underflow(pos + 1)
        }
        map.len -= 1
        true
      }
    }
  } else {
    let idx = -(pos + 1)
    if self.is_leaf() {
      if f(None) is Some(nv) {
        self.insert_kv_at(idx, key, nv)
        map.len += 1
        if self.len > MAX_KEYS {
          let (sk, sv, right) = self.split_build_right()
          map.pending_split = Some({ key: sk, val: sv, right, })
        }
      }
      false
    } else {
      let removed = self.children.unsafe_get(idx).change_rec(map, key, f)
      if removed {
        self.fix_underflow(idx)
      } else if map.pending_split is Some(sp) {
        let old_children = self.len + 1
        self.insert_kv_at(idx, sp.key, sp.val)
        self.insert_child_at(idx + 1, sp.right, old_children)
        if self.len > MAX_KEYS {
          self.split_overfull_into(sp)
        } else {
          map.pending_split = None
        }
      }
      removed
    }
  }
}
