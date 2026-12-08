///|
fn[T : Compare] assert_topk_invariants(sel : TopK[T]) -> Unit raise {
  assert_true(sel.len >= 0 && sel.len <= sel.cap)
  for pos in 1..<sel.len {
    let parent = dary4_parent(pos)
    if sel.keep_largest {
      assert_true(sel.data.unsafe_get(parent) <= sel.data.unsafe_get(pos))
    } else {
      assert_true(sel.data.unsafe_get(parent) >= sel.data.unsafe_get(pos))
    }
  }
}

///|
test "wb_topk_common_verified_helpers" {
  assert_eq(topk_clamp_k(-100), 0)
  assert_eq(topk_clamp_k(0), 0)
  assert_eq(topk_clamp_k(1), 1)
  assert_eq(topk_clamp_k(1024), 1024)
  assert_eq(topk_clamp_k(HEAP_MAX_CAP), HEAP_MAX_CAP)
  assert_eq(topk_clamp_k(HEAP_MAX_CAP + 1), HEAP_MAX_CAP)

  assert_eq(topk_next_len(0, 0), 0)
  assert_eq(topk_next_len(0, 8), 1)
  assert_eq(topk_next_len(7, 8), 8)
  assert_eq(topk_next_len(8, 8), 8)
}

///|
test "wb_topk_structural_invariants_2000_steps" {
  let lg : TopK[Int32] = TopK::largest(23)
  let sm : TopK[Int32] = TopK::smallest(23)
  let mut s = 0x9E37_79B9
  for step in 0..<2000 {
    s = s * 1664525 + 1013904223
    let v = (s >> 5) & 0x7FFF
    ignore(lg.offer(v))
    ignore(sm.offer(v))
    if step % 25 == 0 {
      assert_topk_invariants(lg)
      assert_topk_invariants(sm)
    }
    if step == 1000 {
      lg.clear()
      sm.clear()
      let batch : Array[Int32] = []
      for j in 0..<60 {
        batch.push(j * 37 % 101)
      }
      lg.offer_all(batch)
      sm.offer_all(batch)
      assert_topk_invariants(lg)
      assert_topk_invariants(sm)
    }
  }
  assert_topk_invariants(lg)
  assert_topk_invariants(sm)
}
