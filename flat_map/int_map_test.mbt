///|
test "IntMap edge keys (0, min/max Int32), traits, OCaml/Go/Rust APIs, and iterators" {
  let def : @flat_map.IntMap[String] = Default::default()
  assert_true(def.is_empty())
  assert_eq(def.capacity(), 0)
  assert_false(def.contains(0))
  assert_eq(def.get(0), None)
  assert_eq(def.remove(0), None)
  def.clear()
  def.reserve(0)
  def.shrink_to_fit()
  debug_inspect(def, content="<IntMap: {}>")

  let pairs : FixedArray[(Int32, String)] = [
    (0, "zero"),
    (-2147483648, "min"),
    (2147483647, "max"),
  ]
  let m = @flat_map.IntMap(pairs, capacity=1)
  pairs[0] = (999, "mutated")
  assert_eq(m.get(0), Some("zero"))
  assert_eq(m.get(-2147483648), Some("min"))
  assert_eq(m.get(2147483647), Some("max"))
  assert_eq(m.get(999), None)
  assert_true(m.contains(0))

  // get_or_init, change.
  assert_eq(m.get_or_init(0, () => "unused"), "zero")
  assert_eq(m.get_or_init(7, () => "seven"), "seven")
  m.change(8, _ => None)
  assert_false(m.contains(8))
  m.change(7, prev => Some(prev.unwrap_or("") + "!"))
  assert_eq(m.get(7), Some("seven!"))
  m.change(7, _ => None)
  assert_eq(m.get(7), None)
  m.change(7, _ => Some("reborn"))
  assert_eq(m.get(7), Some("reborn"))
  assert_eq(m.set(7, "SEVEN"), Some("reborn"))

  let single = @flat_map.IntMap([(42, "ok")])
  debug_inspect(single, content="<IntMap: { 42: \"ok\" }>")

  let from_it = @flat_map.IntMap::from_iter(m.to_array().iter())
  assert_true(m == from_it)
  ignore(from_it.set(7, "DIFF"))
  assert_false(m == from_it)
  ignore(from_it.remove(7))
  assert_false(m == from_it)

  assert_eq(m.iter().count(), 4)
  assert_eq(m.keys().count(), 4)
  assert_eq(m.values().count(), 4)
  let ext : Array[(Int32, String)] = []
  m.extract_if((k, _) => k == 7, ext)
  assert_eq(ext, [(7, "SEVEN")])
  let buf : Array[(Int32, String)] = []
  m.append_to(buf)
  assert_eq(buf.length(), 3)
  let visited : Array[(Int32, String)] = []
  m.each((k, v) => visited.push((k, v)))
  assert_eq(visited, buf)
  m.retain((k, _) => k >= 0)
  assert_eq(m.length(), 2)
  m.reserve(100)
  assert_true(m.capacity() >= 128)
  m.shrink_to_fit()
  assert_eq(m.capacity(), 16)
  let drained : Array[(Int32, String)] = []
  m.drain_into(drained)
  assert_eq(drained.length(), 2)
  assert_true(m.is_empty())
  let empty_drain : Array[(Int32, String)] = []
  m.drain_into(empty_drain)
  assert_eq(empty_drain, [])
  m.shrink_to_fit()
  assert_eq(m.capacity(), 0)
}

///|
test "IntMap 15000-step randomized differential test against Map" {
  let rng = Ref(0x11223344AABBCCDDUL)
  let im : @flat_map.IntMap[Int32] = IntMap([])
  let ref_map : Map[Int32, Int32] = Map([])
  for step in 0..<15000 {
    let op = (next_rng(rng) % 12UL).to_int()
    let key = (next_rng(rng) % 256UL).to_int() - 128
    match op {
      0 | 1 | 2 | 3 => {
        let prev = ref_map.get(key)
        ref_map[key] = step
        assert_eq(im.set(key, step), prev)
      }
      4 => {
        let delta = step % 7
        im.change(key, prev => Some(prev.unwrap_or(0) + delta))
        ref_map[key] = ref_map.get(key).unwrap_or(0) + delta
      }
      5 => {
        let exp = match ref_map.get(key) {
          Some(v) => v
          None => {
            ref_map[key] = step + 1
            step + 1
          }
        }
        assert_eq(im.get_or_init(key, () => step + 1), exp)
      }
      6 | 7 | 8 => {
        let prev = ref_map.get(key)
        ref_map.remove(key)
        assert_eq(im.remove(key), prev)
      }
      9 => {
        assert_eq(im.get(key), ref_map.get(key))
        assert_eq(im.contains(key), ref_map.contains(key))
      }
      10 =>
        if step % 300 == 0 {
          let mod_keep = (next_rng(rng) % 3UL).to_int()
          im.retain((k, _) => (k & 3) != mod_keep)
          let to_del : Array[Int32] = []
          for k, _ in ref_map {
            if (k & 3) == mod_keep {
              to_del.push(k)
            }
          }
          for k in to_del {
            ref_map.remove(k)
          }
          im.shrink_to_fit()
        }
      _ =>
        if step % 1500 == 0 {
          im.clear()
          ref_map.clear()
        }
    }
    assert_eq(im.length(), ref_map.length())
    assert_eq(im.is_empty(), ref_map.is_empty())
    if step % 500 == 0 {
      let mut count = 0
      for k, v in im.iter2() {
        assert_eq(ref_map.get(k), Some(v))
        count += 1
      }
      assert_eq(count, ref_map.length())
    }
  }
}

///|
test "int_map empty get_or_init and change" {
  let m : @flat_map.IntMap[Int32] = IntMap([])
  m.change(1, _ => None)
  assert_eq(m.capacity(), 0)
  assert_eq(m.get_or_init(42, () => 420), 420)
  assert_eq(m.get(42), Some(420))
  let m2 : @flat_map.IntMap[Int32] = IntMap([])
  m2.change(7, _ => Some(70))
  assert_eq(m2.get(7), Some(70))
}
