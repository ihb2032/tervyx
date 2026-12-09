///|
fn[T : Compare] assert_dary4_invariant(h : DaryHeap[T]) -> Unit raise {
  assert_true(h.len >= 0 && h.len <= h.cap)
  for i in 1..<h.len {
    let p = dary4_parent(i)
    assert_true(h.data.unsafe_get(p) <= h.data.unsafe_get(i))
  }
}

///|
test "heap_common_4ary_helpers" {
  assert_eq(dary4_parent(1), 0)
  assert_eq(dary4_parent(4), 0)
  assert_eq(dary4_parent(5), 1)
  assert_eq(dary4_parent(20), 4)

  assert_eq(dary4_first_child(0), 1)
  assert_eq(dary4_first_child(1), 5)
  assert_eq(dary4_first_child(4), 17)

  assert_eq(dary4_child_end(1, 10), 5)
  assert_eq(dary4_child_end(5, 7), 7)
  assert_eq(dary4_child_end(5, 5), 5)

  assert_eq(heap_next_cap(0, 1), 8)
  assert_eq(heap_next_cap(4, 5), 8)
  assert_eq(heap_next_cap(8, 9), 16)
  assert_eq(heap_next_cap(8, 50), 50)
  assert_eq(heap_next_cap(HEAP_MAX_CAP / 2 + 1, HEAP_MAX_CAP), HEAP_MAX_CAP)

  assert_eq(heap_last_parent(2), 0)
  assert_eq(heap_last_parent(5), 0)
  assert_eq(heap_last_parent(6), 1)
  assert_eq(heap_last_parent(21), 4)

  assert_eq(heap_reserve_target(10, -5, HEAP_MAX_CAP), 10)
  assert_eq(heap_reserve_target(10, 0, HEAP_MAX_CAP), 10)
  assert_eq(heap_reserve_target(10, 5, HEAP_MAX_CAP), 15)
  assert_eq(heap_reserve_target(10, 2147483647, HEAP_MAX_CAP), HEAP_MAX_CAP)
  assert_eq(heap_index_cap(INDEXED_MAX_CAP), INDEXED_MAX_BUCKETS)
  assert_eq(heap_index_cap(INDEXED_MAX_CAP + 1), INDEXED_MAX_BUCKETS)
}

///|
test "dary_heap_internal_invariant_stress" {
  let h : DaryHeap[Int32] = DaryHeap([])
  let mut rng : UInt32 = 0x1234_5678U
  for step in 0..<2000 {
    rng = rng * 1664525U + 1013904223U
    let v = (rng >> 16).reinterpret_as_int() & 0xFF
    if step % 3 == 0 {
      ignore(h.pop())
    } else if step % 5 == 0 {
      ignore(h.push_pop(v))
    } else {
      h.push(v)
    }
    assert_dary4_invariant(h)
  }
}
