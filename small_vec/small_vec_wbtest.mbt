///|
test "bitset_words_for and bitset_grow_len avoid Int32 overflow at max bounds" {
  assert_eq(bitset_words_for(0), 0)
  assert_eq(bitset_words_for(64), 0)
  assert_eq(bitset_words_for(65), 2)
  assert_eq(bitset_words_for(2147483585), 33554432)
  assert_eq(bitset_words_for(2147483647), 33554432)
  assert_eq(bitset_grow_len(2, 2), 4)
  assert_eq(bitset_grow_len(2, 5), 8)
  assert_eq(
    bitset_grow_len(BITSET_MAX_WORDS / 2, BITSET_MAX_WORDS - 1),
    BITSET_MAX_WORDS,
  )
}
