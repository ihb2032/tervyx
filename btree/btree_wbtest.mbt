///|
fn[K : Compare, V] verify_node(
  node : Node[K, V],
  is_root : Bool,
  lo : K?,
  hi : K?,
) -> (Int32, Int32) raise {
  // Returns (subtree_key_count, subtree_height).
  let n = node.len
  assert_eq(node.keys.length(), NODE_CAP)
  assert_eq(node.vals.length(), NODE_CAP)
  assert_true(n <= MAX_KEYS)
  if is_root {
    assert_true(n >= 1)
  } else {
    assert_true(n >= MIN_KEYS)
  }
  for i in 0..<n {
    let k = node.keys[i]
    if lo is Some(low) {
      assert_true(k.compare(low) > 0)
    }
    if hi is Some(high) {
      assert_true(k.compare(high) < 0)
    }
    if i > 0 {
      assert_true(node.keys[i - 1].compare(k) < 0)
    }
  }
  if node.is_leaf() {
    (n, 1)
  } else {
    assert_eq(node.children.length(), CHILDREN_CAP)
    let mut total = n
    let mut expected_h = 0
    for i in 0..<=n {
      let c_lo = if i == 0 { lo } else { Some(node.keys[i - 1]) }
      let c_hi = if i == n { hi } else { Some(node.keys[i]) }
      let (cnt, h) = verify_node(node.children[i], false, c_lo, c_hi)
      if i == 0 {
        expected_h = h
      } else {
        assert_eq(h, expected_h)
      }
      total += cnt
    }
    (total, expected_h + 1)
  }
}

///|
fn[K : Compare, V] assert_btree_invariants(map : BTreeMap[K, V]) -> Unit raise {
  match map.root {
    None => {
      assert_eq(map.len, 0)
      assert_eq(map.height, 0)
    }
    Some(root) => {
      let (total, h) = verify_node(root, true, None, None)
      assert_eq(total, map.len)
      assert_eq(h, map.height)
    }
  }
}

///|
test "wb: B-Tree structural invariants across multi-level splits, borrows, and merges" {
  let tree : BTreeMap[Int32, Int32] = BTreeMap([])
  assert_btree_invariants(tree)
  // Ascending insert 350 keys -> builds height-3 tree (splits at leaves and internal nodes).
  for i in 0..<350 {
    assert_eq(tree.set(i, i * 2), None)
    if i % 10 == 0 || i > 330 {
      assert_btree_invariants(tree)
    }
  }
  assert_true(tree.height >= 3)
  assert_btree_invariants(tree)

  // Delete from left edge -> exercises right-borrow & right-merge on internal + leaf nodes.
  for i in 0..<180 {
    assert_eq(tree.remove(i), Some(i * 2))
    if i % 5 == 0 {
      assert_btree_invariants(tree)
    }
  }
  // Delete from right edge -> exercises left-borrow & left-merge on internal + leaf nodes.
  for k in 350>..180 {
    assert_eq(tree.remove(k), Some(k * 2))
    if k % 5 == 0 {
      assert_btree_invariants(tree)
    }
  }
  assert_eq(tree.length(), 0)
  assert_btree_invariants(tree)

  // Descending insert 350 keys + interleaved pop_min / pop_max down to empty.
  for j in 350>..0 {
    assert_eq(tree.set(j, j), None)
  }
  assert_btree_invariants(tree)
  let mut lo = 0
  let mut hi = 349
  while lo <= hi {
    assert_eq(tree.pop_min(), Some((lo, lo)))
    lo += 1
    if lo <= hi {
      assert_eq(tree.pop_max(), Some((hi, hi)))
      hi -= 1
    }
    if (hi - lo) % 15 == 0 {
      assert_btree_invariants(tree)
    }
  }
  assert_btree_invariants(tree)
}

///|
test "wb: B-Tree structural invariants under single-traversal change()" {
  let tree : BTreeMap[Int32, Int32] = BTreeMap([])
  for i in 0..<300 {
    tree.change(i, _ => Some(i * 3))
    if i % 15 == 0 {
      assert_btree_invariants(tree)
    }
  }
  assert_true(tree.height >= 3)
  assert_btree_invariants(tree)
  for i in 0..<300 {
    tree.change(i, prev => prev.map(v => v + 1))
  }
  assert_btree_invariants(tree)
  // Delete internal separator keys directly at the root via change().
  if tree.root is Some(r) {
    let root_keys : Array[Int32] = Array(capacity=r.len)
    for i in 0..<r.len {
      root_keys.push(r.keys[i])
    }
    for rk in root_keys {
      tree.change(rk, _ => None)
      assert_btree_invariants(tree)
    }
  }
  for i in 0..<300 {
    tree.change(i, _ => None)
    if i % 15 == 0 {
      assert_btree_invariants(tree)
    }
  }
  assert_true(tree.is_empty())
  assert_btree_invariants(tree)
}
