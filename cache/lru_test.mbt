///|
#derive(Eq, Debug)
priv struct CollideKey {
  id : Int32
}

///|
impl Hash for CollideKey with fn hash_combine(_self, hasher) {
  hasher.combine_int(42)
}

///|
test "lru_cache_zero_and_negative_capacity" {
  let c0 : @cache.LruCache[String, Int32] = LruCache(0)
  let cn : @cache.LruCache[String, Int32] = LruCache(-7)
  assert_eq(c0.capacity(), 0)
  assert_eq(cn.capacity(), 0)
  assert_eq(c0.length(), 0)
  assert_true(c0.is_empty())
  assert_true(c0.is_full())
  assert_eq(c0.contains("a"), false)
  assert_eq(c0.peek("a"), None)
  assert_eq(c0.get("a"), None)
  assert_eq(c0.set("a", 1), None)
  assert_eq(c0.set_evicting("a", 1), Some(("a", 1)))
  assert_eq(c0.get_or_init("a", fn() { 9 }), 9)
  assert_eq(c0.length(), 0)
  let mut saw_none = false
  c0.change("a", cur => {
    saw_none = cur is None
    Some(5)
  })
  assert_true(saw_none)
  c0.change("a", _ => Some(6))
  assert_eq(c0.remove("a"), None)
  assert_eq(c0.pop_lru(), None)
  assert_eq(c0.peek_lru(), None)
  assert_eq(c0.peek_mru(), None)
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
  assert_eq(st.hit_rate(), 0.0)
  let def_stats : @cache.CacheStats = Default::default()
  assert_eq(def_stats.hits(), 0L)
  assert_eq(def_stats.misses(), 0L)
  assert_eq(def_stats.evictions(), 0L)
  assert_eq(def_stats.hit_rate(), 0.0)
  c0.reset_stats()
  assert_eq(c0.stats(), def_stats)
  debug_inspect(c0, content="<LruCache: []>")
}

///|
test "lru_cache_capacity_one" {
  let lru : @cache.LruCache[String, Int32] = LruCache(1)
  assert_eq(lru.capacity(), 1)
  assert_eq(lru.set("a", 1), None)
  assert_true(lru.is_full())
  assert_eq(lru.get("a"), Some(1))
  assert_eq(lru.set("a", 10), Some(1))
  assert_eq(lru.set_evicting("a", 11), None)
  assert_eq(lru.peek("a"), Some(11))
  assert_eq(lru.set("b", 2), None)
  assert_eq(lru.peek("a"), None)
  assert_eq(lru.peek("b"), Some(2))
  assert_eq(lru.set_evicting("c", 3), Some(("b", 2)))
  assert_eq(lru.peek_mru(), Some(("c", 3)))
  assert_eq(lru.peek_lru(), Some(("c", 3)))
  assert_eq(lru.stats().hits(), 1L)
  assert_eq(lru.stats().evictions(), 2L)
  assert_eq(lru.pop_lru(), Some(("c", 3)))
  assert_true(lru.is_empty())
}

///|
test "lru_cache_basic_operations_and_recency" {
  let lru : @cache.LruCache[String, Int32] = LruCache(3)
  assert_eq(lru.set("a", 1), None)
  assert_eq(lru.set("b", 2), None)
  assert_eq(lru.set("c", 3), None)
  assert_true(lru.is_full())
  assert_eq(lru.to_array(), [("c", 3), ("b", 2), ("a", 1)])
  assert_eq(lru.peek_mru(), Some(("c", 3)))
  assert_eq(lru.peek_lru(), Some(("a", 1)))
  // Peek and contains do not change recency or stats.
  assert_true(lru.contains("a"))
  assert_eq(lru.contains("missing"), false)
  assert_eq(lru.peek("a"), Some(1))
  assert_eq(lru.peek("missing"), None)
  assert_eq(lru.to_array(), [("c", 3), ("b", 2), ("a", 1)])
  assert_eq(lru.stats().hits(), 0L)
  assert_eq(lru.stats().misses(), 0L)

  // Get promotes "a" (tail) to MRU; getting MRU is a no-op promotion.
  assert_eq(lru.get("a"), Some(1))
  assert_eq(lru.get("a"), Some(1))
  assert_eq(lru.get("missing"), None)
  assert_eq(lru.to_array(), [("a", 1), ("c", 3), ("b", 2)])
  // Updating existing non-head promotes to MRU.
  assert_eq(lru.set("c", 30), Some(3))
  assert_eq(lru.set_evicting("b", 20), None)
  assert_eq(lru.to_array(), [("b", 20), ("c", 30), ("a", 1)])
  // Eviction drops "a" (tail).
  assert_eq(lru.set_evicting("d", 4), Some(("a", 1)))
  assert_eq(lru.to_array(), [("d", 4), ("b", 20), ("c", 30)])

  // Stats check.
  let st = lru.stats()
  assert_eq(st.hits(), 2L)
  assert_eq(st.misses(), 1L)
  assert_eq(st.evictions(), 1L)
  assert_true(st.hit_rate() > 0.66 && st.hit_rate() < 0.67)
  debug_inspect(st, content="{ hits: 2, misses: 1, evictions: 1 }")
}

///|
test "lru_cache_change_update_get_or_init_remove_clear_export" {
  let lru : @cache.LruCache[String, Int32] = LruCache(3)
  // get_or_init miss then hit
  let mut calls = 0
  let v1 = lru.get_or_init("k1", fn() {
    calls += 1
    10
  })
  assert_eq(v1, 10)
  assert_eq(calls, 1)
  let v2 = lru.get_or_init("k1", fn() {
    calls += 1
    99
  })
  assert_eq(v2, 10)
  assert_eq(calls, 1)

  // change: None -> None (no-op)
  lru.change("absent", cur => {
    assert_eq(cur, None)
    None
  })
  assert_eq(lru.length(), 1)
  // change: None -> Some (insert)
  lru.change("k2", cur => {
    assert_eq(cur, None)
    Some(20)
  })
  // change: None -> Some and Some -> Some (promoting non-head & keeping head)
  lru.change("k3", cur => Some(cur.unwrap_or(0) + 30))
  lru.change("k1", cur => Some(cur.unwrap_or(0) + 1))
  lru.change("k1", cur => Some(cur.unwrap_or(0) + 2))
  assert_eq(lru.to_array(), [("k1", 13), ("k3", 30), ("k2", 20)])
  let visited : Array[(String, Int32)] = []
  lru.each((k, v) => visited.push((k, v)))
  assert_eq(visited, [("k1", 13), ("k3", 30), ("k2", 20)])
  // change: None -> Some when full (evicts tail "k2")
  lru.change("k4", _ => Some(40))
  assert_eq(lru.to_array(), [("k4", 40), ("k1", 13), ("k3", 30)])
  // change: Some -> None (removes middle)
  lru.change("k1", cur => {
    assert_eq(cur, Some(13))
    None
  })
  assert_eq(lru.to_array(), [("k4", 40), ("k3", 30)])

  // remove head, tail, absent, and reuse free slots
  assert_eq(lru.remove("k4"), Some(40))
  assert_eq(lru.remove("missing"), None)
  assert_eq(lru.set("k5", 50), None)
  assert_eq(lru.set("k6", 60), None)
  assert_eq(lru.remove("k3"), Some(30))
  assert_eq(lru.to_array(), [("k6", 60), ("k5", 50)])

  // Iterators, append_to, drain_into, Eq, Debug
  assert_eq(lru.iter().collect(), [("k6", 60), ("k5", 50)])
  assert_eq(lru.iter2().iter().collect(), [("k6", 60), ("k5", 50)])
  assert_eq(lru.keys().collect(), ["k6", "k5"])
  assert_eq(lru.values().collect(), [60, 50])
  let dst : Array[(String, Int32)] = [("pre", 0)]
  lru.append_to(dst)
  assert_eq(dst, [("pre", 0), ("k6", 60), ("k5", 50)])
  let other : @cache.LruCache[String, Int32] = LruCache(5)
  ignore(other.set("k5", 50))
  ignore(other.set("k6", 60))
  assert_eq(lru, other)
  // Different order -> not equal
  ignore(other.get("k5"))
  assert_true(lru != other)
  // Different length -> not equal
  ignore(other.pop_lru())
  assert_true(lru != other)

  let drained : Array[(String, Int32)] = []
  lru.drain_into(drained)
  assert_eq(drained, [("k6", 60), ("k5", 50)])
  assert_true(lru.is_empty())
  // clear on already empty is a safe no-op
  lru.clear()
  assert_true(lru.is_empty())
}

///|
test "lru_cache_heavy_hash_collisions_and_backward_shift" {
  // All keys share the exact same hash, exercising multi-step probing,
  // home-bucket mismatch fallbacks, backward-shift deletion, and slot reuse.
  let lru : @cache.LruCache[CollideKey, Int32] = LruCache(6)
  for i in 0..<6 {
    assert_eq(lru.set({ id: i, }, i * 10), None)
  }
  assert_true(lru.is_full())
  for i in 0..<6 {
    assert_true(lru.contains({ id: i, }))
    assert_eq(lru.peek({ id: i, }), Some(i * 10))
  }
  assert_eq(lru.contains({ id: 99, }), false)
  assert_eq(lru.peek({ id: 99, }), None)
  assert_eq(lru.get({ id: 99, }), None)
  // Update existing deep-probe key via set and set_evicting
  assert_eq(lru.set({ id: 4, }, 44), Some(40))
  assert_eq(lru.set_evicting({ id: 5, }, 55), None)
  assert_eq(lru.get({ id: 3, }), Some(30))
  // Remove middle of collision chain -> backward shift must preserve all others
  assert_eq(lru.remove({ id: 1, }), Some(10))
  assert_eq(lru.remove({ id: 0, }), Some(0))
  assert_eq(lru.remove({ id: 99, }), None)
  assert_eq(lru.peek({ id: 2, }), Some(20))
  assert_eq(lru.peek({ id: 3, }), Some(30))
  assert_eq(lru.peek({ id: 4, }), Some(44))
  assert_eq(lru.peek({ id: 5, }), Some(55))
  // Refill and trigger evictions under full hash collision
  assert_eq(lru.set_evicting({ id: 6, }, 60), None)
  assert_eq(lru.set_evicting({ id: 7, }, 70), None)
  assert_eq(lru.set_evicting({ id: 8, }, 80), Some(({ id: 2, }, 20)))
  assert_eq(lru.set({ id: 9, }, 90), None)
  assert_eq(lru.peek({ id: 2, }), None)
  assert_eq(lru.peek({ id: 4, }), None)
  assert_eq(lru.peek({ id: 8, }), Some(80))
  assert_eq(lru.peek({ id: 9, }), Some(90))
  // Pop all via pop_lru
  let mut popped = 0
  while lru.pop_lru() is Some(_) {
    popped += 1
  }
  assert_eq(popped, 6)
  assert_true(lru.is_empty())
}

///|
test "lru_cache_differential_fuzz_10000_steps" {
  // Deterministic reference model stored in MRU-to-LRU order.
  fn ref_find(xs : Array[(Int32, Int32)], k : Int32) -> Int32 {
    for i in 0..<xs.length() {
      if xs[i].0 == k {
        return i
      }
    }
    -1
  }

  fn ref_promote(xs : Array[(Int32, Int32)], idx : Int32) -> Unit {
    let item = xs[idx]
    for i = idx; i > 0; i = i - 1 {
      xs[i] = xs[i - 1]
    }
    xs[0] = item
  }

  let caps : ReadOnlyArray[Int32] = [1, 2, 3, 5, 8, 16]
  let mut rng : UInt32 = 0x1357_9BDFU
  for ci in 0..<caps.length() {
    let cap = caps[ci]
    let key_space = cap * 2 + 2
    let lru : @cache.LruCache[Int32, Int32] = LruCache(cap)
    let model : Array[(Int32, Int32)] = []
    let mut ref_hits = 0L
    let mut ref_misses = 0L
    let mut ref_evicts = 0L
    let steps = 1700
    for step in 0..<steps {
      rng = rng * 1664525U + 1013904223U
      let op = (rng >> 24).reinterpret_as_int() % 10
      let k = ((rng >> 8).reinterpret_as_int() & 0x7FFF) % key_space
      let v = step
      if op < 3 {
        // get
        let idx = ref_find(model, k)
        let got = lru.get(k)
        if idx >= 0 {
          ref_hits += 1L
          let expected = model[idx].1
          ref_promote(model, idx)
          assert_eq(got, Some(expected))
        } else {
          ref_misses += 1L
          assert_eq(got, None)
        }
      } else if op == 3 {
        // peek
        let idx = ref_find(model, k)
        let expected = if idx >= 0 { Some(model[idx].1) } else { None }
        assert_eq(lru.peek(k), expected)
      } else if op < 6 {
        // set
        let idx = ref_find(model, k)
        let got = lru.set(k, v)
        if idx >= 0 {
          let old = model[idx].1
          model[idx] = (k, v)
          ref_promote(model, idx)
          assert_eq(got, Some(old))
        } else {
          if model.length() == cap {
            ignore(model.pop())
            ref_evicts += 1L
          }
          model.insert(0, (k, v))
          assert_eq(got, None)
        }
      } else if op == 6 {
        // set_evicting
        let idx = ref_find(model, k)
        let got = lru.set_evicting(k, v)
        if idx >= 0 {
          model[idx] = (k, v)
          ref_promote(model, idx)
          assert_eq(got, None)
        } else if model.length() == cap {
          let evicted = model.pop()
          ref_evicts += 1L
          model.insert(0, (k, v))
          assert_eq(got, evicted)
        } else {
          model.insert(0, (k, v))
          assert_eq(got, None)
        }
      } else if op == 7 {
        // remove
        let idx = ref_find(model, k)
        let got = lru.remove(k)
        if idx >= 0 {
          let old = model.remove(idx).1
          assert_eq(got, Some(old))
        } else {
          assert_eq(got, None)
        }
      } else if op == 8 {
        // change
        let idx = ref_find(model, k)
        if step % 2 == 0 {
          lru.change(k, cur => {
            match cur {
              Some(old) => Some(old + 1)
              None => Some(v)
            }
          })
          if idx >= 0 {
            model[idx] = (k, model[idx].1 + 1)
            ref_promote(model, idx)
          } else {
            if model.length() == cap {
              ignore(model.pop())
              ref_evicts += 1L
            }
            model.insert(0, (k, v))
          }
        } else {
          lru.change(k, _ => None)
          if idx >= 0 {
            ignore(model.remove(idx))
          }
        }
      } else {
        // pop_lru
        let got = lru.pop_lru()
        let expected = model.pop()
        assert_eq(got, expected)
      }
      assert_eq(lru.length(), model.length())
      assert_eq(lru.to_array(), model)
    }
    let st = lru.stats()
    assert_eq(st.hits(), ref_hits)
    assert_eq(st.misses(), ref_misses)
    assert_eq(st.evictions(), ref_evicts)
  }
}

///|
test "LruCache re-entrant change and clear GC reset" {
  let lru : @cache.LruCache[Int32, Int32] = LruCache(4)
  ignore(lru.set(1, 10))
  ignore(lru.set(2, 20))
  lru.change(1, prev => {
    ignore(lru.set(3, 30))
    ignore(lru.set(4, 40))
    ignore(lru.set(5, 50))
    Some(prev.unwrap_or(0) + 1)
  })
  assert_eq(lru.peek(1), Some(11))
  lru.change(3, _ => {
    ignore(lru.set(6, 60))
    None
  })
  assert_eq(lru.peek(3), None)
  lru.change(9, _ => {
    ignore(lru.set(7, 70))
    Some(90)
  })
  assert_eq(lru.peek(9), Some(90))
  lru.clear()
  assert_true(lru.is_empty())
  ignore(lru.set(42, 420))
  assert_eq(lru.get(42), Some(420))
}
