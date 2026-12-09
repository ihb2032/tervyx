///|
#derive(Eq, Debug)
priv struct S3CollideKey {
  id : Int32
}

///|
impl Hash for S3CollideKey with fn hash_combine(_self, hasher) {
  hasher.combine_int(77)
}

///|
test "s3_fifo_zero_and_negative_capacity" {
  let c0 : @cache.S3FifoCache[String, Int32] = S3FifoCache(0)
  let cn : @cache.S3FifoCache[String, Int32] = S3FifoCache(-9)
  assert_eq(c0.capacity(), 0)
  assert_eq(cn.capacity(), 0)
  assert_eq(c0.length(), 0)
  assert_eq(c0.small_length(), 0)
  assert_eq(c0.main_length(), 0)
  assert_eq(c0.ghost_length(), 0)
  assert_true(c0.is_empty())
  assert_true(c0.is_full())
  assert_eq(c0.contains("a"), false)
  assert_eq(c0.peek("a"), None)
  assert_eq(c0.get("a"), None)
  assert_eq(c0.set("a", 1), None)
  assert_eq(c0.set_evicting("a", 1), Some(("a", 1)))
  assert_eq(c0.get_or_init("a", fn() { 42 }), 42)
  let mut saw_none = false
  c0.change("a", cur => {
    saw_none = cur is None
    Some(5)
  })
  assert_true(saw_none)
  c0.change("a", _ => Some(6))
  assert_eq(c0.remove("a"), None)
  c0.clear()
  let dst : Array[(String, Int32)] = []
  c0.append_to(dst)
  c0.drain_into(dst)
  assert_eq(dst, [])
  assert_eq(c0.to_array(), [])
  assert_eq(c0.iter().collect(), [])
  assert_eq(c0.iter2().iter().collect(), [])
  assert_eq(c0.keys().collect(), [])
  assert_eq(c0.values().collect(), [])
  assert_eq(c0, cn)
  let st = c0.stats()
  assert_eq(st.hits(), 0L)
  assert_eq(st.misses(), 2L)
  assert_eq(st.evictions(), 0L)
  c0.reset_stats()
  assert_eq(c0.stats(), Default::default())
  debug_inspect(c0, content="<S3FifoCache: []>")
}

///|
test "s3_fifo_capacity_one_main_only" {
  let c : @cache.S3FifoCache[String, Int32] = S3FifoCache(1)
  assert_eq(c.capacity(), 1)
  assert_eq(c.set("a", 1), None)
  assert_true(c.is_full())
  assert_eq(c.small_length(), 0)
  assert_eq(c.main_length(), 1)
  // Saturate 2-bit freq (0 -> 1 -> 2 -> 3 -> 3)
  for _ in 0..<5 {
    assert_eq(c.get("a"), Some(1))
  }
  // Updating existing entry keeps it in Main and returns old value.
  assert_eq(c.set("a", 10), Some(1))
  assert_eq(c.set_evicting("a", 11), None)
  assert_eq(c.peek("a"), Some(11))
  // Evicting single Main entry exercises second-chance decrement 3 -> 2 -> 1 -> 0 -> evict.
  assert_eq(c.set_evicting("b", 2), Some(("a", 11)))
  assert_eq(c.peek("a"), None)
  assert_eq(c.peek("b"), Some(2))
  assert_eq(c.set("c", 3), None)
  assert_eq(c.peek("b"), None)
  assert_eq(c.peek("c"), Some(3))
  assert_eq(c.stats().hits(), 5L)
  assert_eq(c.stats().evictions(), 2L)
  // Iterators when Small is empty and Main is non-empty.
  assert_eq(c.iter().collect(), [("c", 3)])
  assert_eq(c.iter2().iter().collect(), [("c", 3)])
  assert_eq(c.keys().collect(), ["c"])
  assert_eq(c.values().collect(), [3])
  assert_eq(c.remove("c"), Some(3))
  assert_true(c.is_empty())
}

///|
test "s3_fifo_small_promotion_ghost_admission_and_main_second_chance" {
  // Capacity 4 => small_cap = 1, main_cap = 3.
  let c : @cache.S3FifoCache[String, Int32] = S3FifoCache(4)
  // Fill cache: all 4 start in Small when Ghost is empty.
  assert_eq(c.set("k1", 1), None)
  assert_eq(c.set("k2", 2), None)
  assert_eq(c.set("k3", 3), None)
  assert_eq(c.set("k4", 4), None)
  assert_eq(c.small_length(), 4)
  assert_eq(c.main_length(), 0)
  // Access k1 once so it promotes to Main when Small evicts; leave k2 cold.
  assert_eq(c.get("k1"), Some(1))
  // Insert k5: pops k1 (freq=1 -> promoted to Main), then pops k2 (freq=0 -> evicted to Ghost!).
  assert_eq(c.set_evicting("k5", 5), Some(("k2", 2)))
  assert_eq(c.peek("k1"), Some(1))
  assert_eq(c.peek("k2"), None)
  assert_eq(c.main_length(), 1)
  assert_eq(c.small_length(), 3)
  assert_eq(c.ghost_length(), 1)
  // Re-insert k2: hits Ghost -> admitted directly into Main!
  // Meanwhile Small evicts k3 (freq=0 -> pushed to Ghost).
  assert_eq(c.set_evicting("k2", 20), Some(("k3", 3)))
  assert_eq(c.peek("k2"), Some(20))
  assert_eq(c.main_length(), 2)
  assert_eq(c.small_length(), 2)
  assert_eq(c.ghost_length(), 1)
  // Access k1 twice in Main, then drain Small into Main so Main eviction runs.
  assert_eq(c.get("k1"), Some(1))
  assert_eq(c.get("k1"), Some(1))
  assert_eq(c.get("k4"), Some(4))
  assert_eq(c.get("k5"), Some(5))
  // Insert k6: k4 (freq=1 -> Main), k5 (freq=1 -> Main); now small_len=0 < small_cap=1,
  // so Main evicts: k1 has freq=2 (second chance -> freq=1, back of Main),
  // k2 has freq=0 -> evicted from Main!
  assert_eq(c.set_evicting("k6", 6), Some(("k2", 20)))
  assert_eq(c.peek("k1"), Some(1))
  assert_eq(c.peek("k2"), None)
  assert_eq(c.peek("k6"), Some(6))
}

///|
test "s3_fifo_scan_resistance_beats_lru" {
  // 100-entry cache: warm 60 hot working-set keys (3 accesses each), then run
  // a 120-key one-hit sequential scan, then re-read the 60 hot keys.
  let s3 : @cache.S3FifoCache[Int32, Int32] = S3FifoCache(100)
  let lru : @cache.LruCache[Int32, Int32] = LruCache(100)
  for k in 0..<60 {
    ignore(s3.set(k, k))
    ignore(lru.set(k, k))
  }
  for _ in 0..<3 {
    for k in 0..<60 {
      ignore(s3.get(k))
      ignore(lru.get(k))
    }
  }
  // One-hit sequential scan larger than cache capacity (120 > 100).
  for k in 1000..<1120 {
    ignore(s3.set(k, k))
    ignore(lru.set(k, k))
  }
  let mut s3_hits = 0
  let mut lru_hits = 0
  for k in 0..<60 {
    if s3.peek(k) is Some(_) {
      s3_hits += 1
    }
    if lru.peek(k) is Some(_) {
      lru_hits += 1
    }
  }
  // LRU is completely flushed by the 120-key scan, while S3-FIFO protects Main.
  assert_eq(lru_hits, 0)
  assert_true(s3_hits >= 50)
}

///|
test "s3_fifo_change_update_remove_iter_eq_clear" {
  let c : @cache.S3FifoCache[String, Int32] = S3FifoCache(5)
  // get_or_init miss then hit
  let mut calls = 0
  assert_eq(
    c.get_or_init("a", fn() {
      calls += 1
      1
    }),
    1,
  )
  assert_eq(
    c.get_or_init("a", fn() {
      calls += 1
      99
    }),
    1,
  )
  assert_eq(calls, 1)

  // change: None -> None, None -> Some, Some -> Some (saturating), Some -> None
  c.change("absent", cur => {
    assert_eq(cur, None)
    None
  })
  c.change("b", _ => Some(2))
  c.change("c", cur => Some(cur.unwrap_or(0) + 3))
  // Saturate "a" via repeated change so both nf != fr and nf == fr branches execute.
  for _ in 0..<4 {
    c.change("a", cur => Some(cur.unwrap_or(0) + 1))
  }
  assert_eq(c.peek("a"), Some(5))
  assert_eq(c.set("d", 4), None)
  assert_eq(c.set("e", 5), None)
  // Promote "a", "b" to Main and evict "c" to Ghost; now both Small and Main are non-empty.
  assert_eq(c.get("b"), Some(2))
  assert_eq(c.set("f", 6), None)
  assert_true(c.small_length() > 0 && c.main_length() > 0)

  // Iterators & each spanning Small -> Main
  let arr = c.to_array()
  let visited : Array[(String, Int32)] = []
  c.each((k, v) => visited.push((k, v)))
  assert_eq(visited, arr)
  assert_eq(c.iter().collect(), arr)
  assert_eq(c.iter2().iter().collect(), arr)
  assert_eq(c.keys().collect().length(), arr.length())
  assert_eq(c.values().collect().length(), arr.length())

  // Remove head, middle, tail across both Small and Main, plus free-slot reuse
  assert_eq(c.remove("missing"), None)
  // Remove from Main ("a" is head of Main, "b" is tail of Main)
  assert_eq(c.remove("a"), Some(5))
  assert_eq(c.remove("b"), Some(2))
  assert_eq(c.main_length(), 0)
  // Now Small is non-empty and Main is empty: test iterators in this mode too.
  let small_only = c.to_array()
  assert_eq(c.iter().collect(), small_only)
  assert_eq(c.keys().collect().length(), small_only.length())
  assert_eq(c.values().collect().length(), small_only.length())
  // Remove middle ("e"), head ("d"), tail ("f") from Small + change Some -> None
  c.change("e", _ => None)
  assert_eq(c.remove("d"), Some(4))
  assert_eq(c.remove("f"), Some(6))
  assert_true(c.is_empty())

  // Reuse free slots and test append_to / drain_into / Eq / clear
  assert_eq(c.set("x", 10), None)
  assert_eq(c.set("y", 20), None)
  let dst : Array[(String, Int32)] = [("pre", 0)]
  c.append_to(dst)
  assert_eq(dst, [("pre", 0), ("x", 10), ("y", 20)])

  let other : @cache.S3FifoCache[String, Int32] = S3FifoCache(5)
  ignore(other.set("x", 10))
  ignore(other.set("y", 20))
  assert_eq(c, other)
  ignore(other.set("y", 99))
  assert_true(c != other)
  ignore(other.set("z", 30))
  assert_true(c != other)

  // Compare equal and unequal Main entries
  let m1 : @cache.S3FifoCache[String, Int32] = S3FifoCache(1)
  let m2 : @cache.S3FifoCache[String, Int32] = S3FifoCache(1)
  ignore(m1.set("k", 1))
  ignore(m2.set("k", 1))
  assert_eq(m1, m2)
  ignore(m2.set("k", 2))
  assert_true(m1 != m2)
  let drained_main : Array[(String, Int32)] = []
  m1.drain_into(drained_main)
  assert_eq(drained_main, [("k", 1)])
  assert_true(m1.is_empty())

  let drained : Array[(String, Int32)] = []
  c.drain_into(drained)
  assert_eq(drained, [("x", 10), ("y", 20)])
  assert_true(c.is_empty())
  assert_eq(c.ghost_length(), 0)
  // Second clear on already-empty cache is a safe no-op.
  c.clear()
  assert_true(c.is_empty())
}

///|
test "s3_fifo_heavy_hash_collisions" {
  let c : @cache.S3FifoCache[S3CollideKey, Int32] = S3FifoCache(6)
  for i in 0..<6 {
    assert_eq(c.set({ id: i, }, i * 10), None)
  }
  for i in 0..<6 {
    assert_true(c.contains({ id: i, }))
    assert_eq(c.peek({ id: i, }), Some(i * 10))
  }
  assert_eq(c.contains({ id: 99, }), false)
  assert_eq(c.peek({ id: 99, }), None)
  assert_eq(c.get({ id: 99, }), None)
  // Update deep-probe keys via set & set_evicting (both non-saturated and saturated)
  for _ in 0..<4 {
    assert_eq(c.get({ id: 4, }), Some(40))
  }
  assert_eq(c.set({ id: 4, }, 44), Some(40))
  assert_eq(c.set_evicting({ id: 4, }, 45), None)
  assert_eq(c.set_evicting({ id: 5, }, 55), None)
  assert_eq(c.remove({ id: 1, }), Some(10))
  assert_eq(c.remove({ id: 99, }), None)
  // Refill and trigger evictions under full hash collision
  for i in 6..<16 {
    ignore(c.set_evicting({ id: i, }, i * 10))
  }
  assert_eq(c.length(), 6)
  assert_eq(c.small_length() + c.main_length(), 6)
}

///|
test "S3FifoCache re-entrant change and clear GC reset" {
  let c : @cache.S3FifoCache[Int32, Int32] = S3FifoCache(4)
  ignore(c.set(1, 10))
  ignore(c.set(2, 20))
  c.change(1, prev => {
    ignore(c.set(3, 30))
    ignore(c.set(4, 40))
    ignore(c.set(5, 50))
    Some(prev.unwrap_or(0) + 1)
  })
  assert_eq(c.peek(1), Some(11))
  c.change(3, _ => {
    ignore(c.set(6, 60))
    None
  })
  assert_eq(c.peek(3), None)
  c.change(9, _ => {
    ignore(c.set(7, 70))
    Some(90)
  })
  assert_eq(c.peek(9), Some(90))
  c.clear()
  assert_true(c.is_empty())
  ignore(c.set(42, 420))
  assert_eq(c.get(42), Some(420))
}
