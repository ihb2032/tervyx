///|
#derive(Eq, Debug)
priv struct S3ExactKey {
  id : Int32
  h : Int32
}

///|
impl Hash for S3ExactKey with fn hash_combine(self, hasher) {
  hasher.combine_int(self.id)
}

///|
impl Hash for S3ExactKey with fn hash(self) {
  self.h
}

///|
fn[K, V] assert_s3fifo_invariants(c : S3FifoCache[K, V]) -> Unit raise {
  assert_eq(c.small_len + c.main_len, c.len)
  assert_true(c.len >= 0 && c.len <= c.max_cap)

  // Verify Small doubly-linked list
  let mut scount = 0
  let mut cur = c.small_head
  let mut prev = EMPTY_SLOT
  while cur != EMPTY_SLOT {
    assert_eq(c.prev.unsafe_get(cur), prev)
    assert_eq(c.meta.unsafe_get(cur) & QUEUE_MAIN, 0)
    let f = c.meta.unsafe_get(cur) & 3
    assert_true(f >= 0 && f <= 3)
    prev = cur
    cur = c.next.unsafe_get(cur)
    scount += 1
    assert_true(scount <= c.max_cap)
  }
  assert_eq(scount, c.small_len)
  assert_eq(prev, c.small_tail)

  // Verify Main doubly-linked list
  let mut mcount = 0
  cur = c.main_head
  prev = EMPTY_SLOT
  while cur != EMPTY_SLOT {
    assert_eq(c.prev.unsafe_get(cur), prev)
    assert_eq(c.meta.unsafe_get(cur) & QUEUE_MAIN, QUEUE_MAIN)
    let f = c.meta.unsafe_get(cur) & 3
    assert_true(f >= 0 && f <= 3)
    prev = cur
    cur = c.next.unsafe_get(cur)
    mcount += 1
    assert_true(mcount <= c.max_cap)
  }
  assert_eq(mcount, c.main_len)
  assert_eq(prev, c.main_tail)

  // Verify hash index count equals `len`
  let mut indexed = 0
  for i in 0..<c.bucket_slots.length() {
    if c.bucket_slots.unsafe_get(i) != EMPTY_SLOT {
      indexed += 1
    }
  }
  assert_eq(indexed, c.len)

  // Verify Ghost active count equals non-zero entries in ghost_table
  let mut gcount = 0
  for i in 0..<c.ghost_table.length() {
    if c.ghost_table.unsafe_get(i) != 0 {
      gcount += 1
    }
  }
  assert_eq(gcount, c.ghost_active)
}

///|
test "cache_common_s3fifo_helpers" {
  assert_eq(s3fifo_small_cap(0), 0)
  assert_eq(s3fifo_small_cap(1), 0)
  assert_eq(s3fifo_small_cap(2), 1)
  assert_eq(s3fifo_small_cap(19), 1)
  assert_eq(s3fifo_small_cap(20), 2)
  assert_eq(s3fifo_small_cap(100), 10)

  assert_eq(s3fifo_inc_freq(0), 1)
  assert_eq(s3fifo_inc_freq(2), 3)
  assert_eq(s3fifo_inc_freq(3), 3)

  assert_eq(s3fifo_dec_freq(3), 2)
  assert_eq(s3fifo_dec_freq(1), 0)
  assert_eq(s3fifo_dec_freq(0), 0)

  assert_eq(s3fifo_ghost_sets(0), 0)
  assert_eq(s3fifo_ghost_sets(1), 1)
  assert_eq(s3fifo_ghost_sets(4), 1)
  assert_eq(s3fifo_ghost_sets(5), 2)
  assert_eq(s3fifo_ghost_sets(231), 64)
  assert_eq(s3fifo_ghost_sets(CACHE_MAX_CAP), GHOST_MAX_SETS)

  assert_eq(ghost_fp(0), 1)
  assert_eq(ghost_fp(42), 42)
}

///|
test "s3_fifo_ghost_4way_all_lanes_and_zero_hash" {
  // Capacity 4 => small_cap=1, main_cap=3 => ghost_sets=1 (4 slots in set 0).
  let c : S3FifoCache[S3ExactKey, Int32] = S3FifoCache(4)
  // Test ghost_take on empty set
  assert_eq(c.ghost_take(11), false)
  // Push 4 distinct fingerprints into set 0: [44, 33, 22, 11]
  c.ghost_push(11)
  c.ghost_push(22)
  c.ghost_push(33)
  c.ghost_push(44)
  assert_eq(c.ghost_length(), 4)
  // Deduplication check for all 4 lanes
  c.ghost_push(11)
  c.ghost_push(22)
  c.ghost_push(33)
  c.ghost_push(44)
  assert_eq(c.ghost_length(), 4)
  // Overflow push evicts oldest (11), keeps ghost_active == 4: [55, 44, 33, 22]
  c.ghost_push(55)
  assert_eq(c.ghost_length(), 4)
  // Miss on full non-empty set
  assert_eq(c.ghost_take(99), false)
  // Hit lane 3 (oldest = 22), lane 2 (33), lane 1 (44), lane 0 (55)
  assert_true(c.ghost_take(22))
  assert_eq(c.ghost_length(), 3)
  c.ghost_push(66) // [66, 55, 44, 33]
  assert_true(c.ghost_take(44)) // lane 2
  assert_true(c.ghost_take(55)) // lane 1
  assert_true(c.ghost_take(66)) // lane 0
  assert_true(c.ghost_take(33)) // lane 0
  assert_eq(c.ghost_length(), 0)

  // Real eviction with h == 0 (exercises ghost_fp(0) == 1) and wrap-around
  // backward-shift deletion (both shift and non-shift branches).
  let k0 = S3ExactKey::{ id: 0, h: 0, }
  let k1 = S3ExactKey::{ id: 1, h: 14, }
  let k2 = S3ExactKey::{ id: 2, h: 14, }
  let k3 = S3ExactKey::{ id: 3, h: 15, }
  let k4 = S3ExactKey::{ id: 4, h: 1, }
  ignore(c.set(k0, 0))
  ignore(c.set(k1, 1))
  ignore(c.set(k2, 2))
  ignore(c.set(k3, 3))
  // Evicts k0 (h == 0 -> ghost_fp(0) == 1).
  assert_eq(c.set_evicting(k4, 4), Some((k0, 0)))
  assert_eq(c.ghost_length(), 1)
  // Remove k1 (bucket 14): k2 shifts, k3 wraps & shifts, k4 (home 1) does not shift.
  assert_eq(c.remove(k1), Some(1))
  assert_eq(c.peek(k2), Some(2))
  assert_eq(c.peek(k3), Some(3))
  assert_eq(c.peek(k4), Some(4))
  assert_s3fifo_invariants(c)
}

///|
test "s3_fifo_split_int32_stat_carry_and_unlink_main_middle" {
  // Exercise STAT_CARRY rollover on hit_lo, miss_lo, evict_lo.
  let c : S3FifoCache[Int32, Int32] = S3FifoCache(4)
  ignore(c.set(1, 10))
  c.hit_lo = STAT_CARRY - 1
  c.miss_lo = STAT_CARRY - 1
  c.evict_lo = STAT_CARRY - 1
  assert_eq(c.get(1), Some(10))
  assert_eq(c.get(999), None)
  ignore(c.set(2, 20))
  ignore(c.set(3, 30))
  ignore(c.set(4, 40))
  ignore(c.get(2))
  ignore(c.get(3))
  // Promote 1, 2, 3 into Main (3-element Main list), evict 4.
  ignore(c.set(5, 50))
  assert_eq(c.hit_lo, 2)
  assert_eq(c.hit_hi, 1)
  assert_eq(c.miss_lo, 0)
  assert_eq(c.miss_hi, 1)
  assert_eq(c.evict_lo, 0)
  assert_eq(c.evict_hi, 1)
  assert_eq(c.main_length(), 3)
  // Unlink middle of Main (2), then tail (3), then head (1) -> covers all Main unlink branches!
  assert_eq(c.remove(2), Some(20))
  assert_eq(c.remove(3), Some(30))
  assert_eq(c.remove(1), Some(10))
  assert_eq(c.main_length(), 0)
  assert_s3fifo_invariants(c)
}

///|
test "s3_fifo_randomized_invariant_stress_5000_steps" {
  let caps : ReadOnlyArray[Int32] = [1, 2, 3, 5, 10, 20]
  let mut rng : UInt32 = 0x2468_ACE1U
  for ci in 0..<caps.length() {
    let cap = caps[ci]
    let key_space = cap * 3 + 2
    let c : S3FifoCache[Int32, Int32] = S3FifoCache(cap)
    let mut hits = 0L
    let mut misses = 0L
    for step in 0..<850 {
      rng = rng * 1664525U + 1013904223U
      let op = (rng >> 24).reinterpret_as_int() % 10
      let k = ((rng >> 8).reinterpret_as_int() & 0x7FFF) % key_space
      if op < 3 {
        match c.get(k) {
          Some(_) => hits += 1L
          None => misses += 1L
        }
      } else if op == 3 {
        ignore(c.peek(k))
      } else if op < 6 {
        ignore(c.set(k, step))
      } else if op == 6 {
        ignore(c.set_evicting(k, step))
      } else if op == 7 {
        ignore(c.remove(k))
      } else if op == 8 {
        c.change(k, cur => {
          match cur {
            Some(old) => if step % 2 == 0 { Some(old + 1) } else { None }
            None => if step % 2 == 0 { Some(step) } else { None }
          }
        })
      } else if step % 97 == 0 {
        c.clear()
      } else {
        ignore(c.contains(k))
      }
      assert_s3fifo_invariants(c)
    }
    let st = c.stats()
    assert_eq(st.hits(), hits)
    assert_eq(st.misses(), misses)
  }
}
