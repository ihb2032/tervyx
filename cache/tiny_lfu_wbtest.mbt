///|
test "cache_common verified helpers full branch coverage" {
  assert_eq(clamp_sketch_cap(-10), 8)
  assert_eq(clamp_sketch_cap(8), 8)
  assert_eq(clamp_sketch_cap(100), 100)
  assert_eq(clamp_sketch_cap(SKETCH_MAX_WORDS), SKETCH_MAX_WORDS)
  assert_eq(clamp_sketch_cap(SKETCH_MAX_WORDS + 1), SKETCH_MAX_WORDS)

  assert_eq(sketch_table_words(0), 8)
  assert_eq(sketch_table_words(8), 8)
  assert_eq(sketch_table_words(9), 16)
  assert_eq(sketch_table_words(64), 64)
  assert_eq(sketch_table_words(SKETCH_MAX_WORDS), SKETCH_MAX_WORDS)
  assert_eq(
    grow_sketch_pow2(SKETCH_MAX_WORDS / 2 + 1, SKETCH_MAX_WORDS),
    SKETCH_MAX_WORDS,
  )

  assert_eq(sketch_sample_size(8), 80)
  assert_eq(sketch_sample_size(64), 640)

  // Exercise all 4 branches of sketch_min4
  assert_eq(sketch_min4(1, 2, 3, 4), 1)
  assert_eq(sketch_min4(4, 1, 3, 2), 1)
  assert_eq(sketch_min4(4, 3, 1, 2), 1)
  assert_eq(sketch_min4(4, 3, 2, 1), 1)

  // Exercise normal and clamped branches of sketch_halved_size
  assert_eq(sketch_halved_size(100, 40), 45)
  assert_eq(sketch_halved_size(5, 40), 0)
  assert_eq(sketch_halved_size(0, 0), 0)
}
