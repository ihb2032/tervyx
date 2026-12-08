///|
#derive(Eq, Debug)
priv struct HeapExactKey {
  id : Int32
  h : Int32
}

///|
impl Hash for HeapExactKey with fn hash_combine(self, hasher) {
  hasher.combine_int(self.id)
}

///|
impl Hash for HeapExactKey with fn hash(self) {
  self.h
}

///|
fn[K, P : Compare] assert_indexed_heap_invariants(
  pq : IndexedHeap[K, P],
) -> Unit raise {
  assert_true(pq.len >= 0 && pq.len <= pq.entry_cap)
  for pos in 1..<pq.len {
    let parent = dary4_parent(pos)
    assert_true(pq.pris.unsafe_get(parent) <= pq.pris.unsafe_get(pos))
  }
  for pos in 0..<pq.len {
    let b = pq.buckets.unsafe_get(pos)
    assert_true(b >= 0 && b < pq.bucket_cap)
    assert_eq(pq.bucket_pos.unsafe_get(b), pos)
    assert_eq(pq.bucket_hashes.unsafe_get(b), pq.hashes.unsafe_get(pos))
  }
  let mut occupied = 0
  for b in 0..<pq.bucket_pos.length() {
    if pq.bucket_pos.unsafe_get(b) != EMPTY_BUCKET {
      occupied += 1
    }
  }
  assert_eq(occupied, pq.len)
}

///|
test "heap_common_indexed_helpers" {
  assert_eq(heap_index_cap(-5), 0)
  assert_eq(heap_index_cap(0), 0)
  assert_eq(heap_index_cap(1), 16)
  assert_eq(heap_index_cap(8), 16)
  assert_eq(heap_index_cap(9), 32)
  assert_eq(heap_index_cap(256), 512)

  assert_eq(heap_probe_dist(5, 3, 16), 2)
  assert_eq(heap_probe_dist(3, 3, 16), 0)
  assert_eq(heap_probe_dist(1, 14, 16), 3)
}

///|
test "indexed_heap_wraparound_backward_shift_preserves_bijection" {
  // Capacity 6 => bucket_cap = 16 (mask 15).
  // k0 at home 14, k1 at home 14 (-> 15), k2 at home 15 (-> 0), k3 at home 1 (-> 1).
  let pq : IndexedHeap[HeapExactKey, Int32] = IndexedHeap([], capacity=6)
  ignore(pq.set({ id: 0, h: 14, }, 10))
  ignore(pq.set({ id: 1, h: 14, }, 20))
  ignore(pq.set({ id: 2, h: 15, }, 30))
  ignore(pq.set({ id: 3, h: 1, }, 40))
  assert_indexed_heap_invariants(pq)
  // Pop k0 (bucket 14): k1 shifts to 14, k2 wraps from 0 -> 15, k3 stays at 1!
  // Also k3 was the last heap element shifted into root 0 -> verifies buckets[last]
  // was updated by backward shift BEFORE pop read it!
  assert_eq(pq.pop(), Some(({ id: 0, h: 14, }, 10)))
  assert_indexed_heap_invariants(pq)
  assert_eq(pq.get_priority({ id: 1, h: 14, }), Some(20))
  assert_eq(pq.get_priority({ id: 2, h: 15, }), Some(30))
  assert_eq(pq.get_priority({ id: 3, h: 1, }), Some(40))
  // Also test set() slow path when pos0 == EMPTY_BUCKET and len == entry_cap
  let pq2 : IndexedHeap[HeapExactKey, Int32] = IndexedHeap([], capacity=8)
  for i in 0..<8 {
    ignore(pq2.set({ id: i, h: i, }, i))
  }
  ignore(pq2.set({ id: 8, h: 8, }, 8))
  assert_indexed_heap_invariants(pq2)
}

///|
test "indexed_heap_bijection_invariant_stress_2000_steps" {
  let pq : IndexedHeap[Int32, Int32] = IndexedHeap([])
  let mut rng : UInt32 = 0x8765_4321U
  for step in 0..<2000 {
    rng = rng * 1664525U + 1013904223U
    let op = (rng >> 24).reinterpret_as_int() % 6
    let k = ((rng >> 12).reinterpret_as_int() & 0x7FFF) % 32
    let p = (rng >> 4).reinterpret_as_int() & 0xFF
    if op == 0 {
      ignore(pq.set(k, p))
    } else if op == 1 {
      ignore(pq.decrease_priority(k, p))
    } else if op == 2 {
      ignore(pq.increase_priority(k, p))
    } else if op == 3 {
      ignore(pq.pop())
    } else if op == 4 {
      ignore(pq.remove(k))
    } else if step % 80 == 0 {
      pq.clear()
    } else {
      pq.change_priority(k, cur => Some(cur.unwrap_or(0) + 1))
    }
    assert_indexed_heap_invariants(pq)
  }
}
