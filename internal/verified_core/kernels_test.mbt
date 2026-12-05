///|
test "swiss_max_load and swiss_next_pow2_cap" {
  assert_eq(@verified_core.swiss_max_load(16), 14)
  assert_eq(@verified_core.swiss_max_load(32), 28)
  assert_eq(@verified_core.swiss_max_load(64), 56)
  assert_eq(@verified_core.swiss_next_pow2_cap(-5), 0)
  assert_eq(@verified_core.swiss_next_pow2_cap(0), 0)
  assert_eq(@verified_core.swiss_next_pow2_cap(1), 16)
  assert_eq(@verified_core.swiss_next_pow2_cap(14), 16)
  assert_eq(@verified_core.swiss_next_pow2_cap(15), 32)
  assert_eq(@verified_core.swiss_next_pow2_cap(28), 32)
  assert_eq(@verified_core.swiss_next_pow2_cap(29), 64)
}

///|
test "ordered binary search kernels" {
  let empty : FixedArray[Int32] = []
  assert_eq(@verified_core.lower_bound_prefix(empty, 0, 5), 0)
  assert_eq(@verified_core.upper_bound_prefix(empty, 0, 5), 0)
  assert_eq(@verified_core.btree_search_prefix(empty, 0, 5), (false, 0))
  let dups : FixedArray[Int32] = [1, 3, 3, 3, 7, 9, 99]
  assert_eq(@verified_core.lower_bound_prefix(dups, 6, 0), 0)
  assert_eq(@verified_core.lower_bound_prefix(dups, 6, 3), 1)
  assert_eq(@verified_core.lower_bound_prefix(dups, 6, 4), 4)
  assert_eq(@verified_core.lower_bound_prefix(dups, 6, 10), 6)
  assert_eq(@verified_core.upper_bound_prefix(dups, 6, 0), 0)
  assert_eq(@verified_core.upper_bound_prefix(dups, 6, 3), 4)
  assert_eq(@verified_core.upper_bound_prefix(dups, 6, 9), 6)
  assert_eq(@verified_core.upper_bound_prefix(dups, 6, 10), 6)
  let strict : FixedArray[Int32] = [2, 5, 8, 12, 20]
  assert_eq(@verified_core.btree_search_prefix(strict, 5, 1), (false, 0))
  assert_eq(@verified_core.btree_search_prefix(strict, 5, 2), (true, 0))
  assert_eq(@verified_core.btree_search_prefix(strict, 5, 8), (true, 2))
  assert_eq(@verified_core.btree_search_prefix(strict, 5, 10), (false, 3))
  assert_eq(@verified_core.btree_search_prefix(strict, 5, 20), (true, 4))
  assert_eq(@verified_core.btree_search_prefix(strict, 5, 25), (false, 5))
}

///|
test "generational arena, bitset, capacity, and btree balance kernels" {
  let free1 = @verified_core.gen_retire(1)
  assert_eq(free1, 2)
  let live2 = @verified_core.gen_reuse(free1)
  assert_eq(live2, 3)
  assert_eq(@verified_core.clamp_nonneg(-10), 0)
  assert_eq(@verified_core.clamp_nonneg(0), 0)
  assert_eq(@verified_core.clamp_nonneg(42), 42)
  assert_eq(@verified_core.bitset_words_for(-1), 0)
  assert_eq(@verified_core.bitset_words_for(64), 0)
  assert_eq(@verified_core.bitset_words_for(65), 2)
  assert_eq(@verified_core.bitset_words_for(128), 2)
  assert_eq(@verified_core.bitset_words_for(129), 3)
  assert_eq(@verified_core.bitset_addr(0), (0, 0))
  assert_eq(@verified_core.bitset_addr(63), (0, 63))
  assert_eq(@verified_core.bitset_addr(64), (1, 0))
  assert_eq(@verified_core.bitset_addr(130), (2, 2))
  assert_eq(@verified_core.btree_split_counts(7, 15), (7, 8))
  assert_eq(@verified_core.btree_merge_count(7, 15), 14)
}

///|
test "BytesView scanning kernels" {
  let empty : BytesView = b""
  assert_eq(@verified_core.find_byte_verified(empty, b'a'), None)
  assert_eq(@verified_core.rfind_byte_verified(empty, b'a'), None)
  assert_eq(@verified_core.find_byte2_verified(empty, b'a', b'b'), None)
  assert_eq(@verified_core.find_byte3_verified(empty, b'a', b'b', b'c'), None)
  assert_true(@verified_core.is_valid_ascii_verified(empty))
  let text : BytesView = b"abracadabra"
  assert_eq(@verified_core.find_byte_verified(text, b'a'), Some(0))
  assert_eq(@verified_core.find_byte_verified(text, b'd'), Some(6))
  assert_eq(@verified_core.find_byte_verified(text, b'z'), None)
  assert_eq(@verified_core.rfind_byte_verified(text, b'a'), Some(10))
  assert_eq(@verified_core.rfind_byte_verified(text, b'b'), Some(8))
  assert_eq(@verified_core.rfind_byte_verified(text, b'z'), None)
  assert_eq(@verified_core.find_byte2_verified(text, b'd', b'c'), Some(4))
  assert_eq(@verified_core.find_byte2_verified(text, b'x', b'y'), None)
  assert_eq(@verified_core.find_byte3_verified(text, b'z', b'd', b'r'), Some(2))
  assert_eq(@verified_core.find_byte3_verified(text, b'x', b'y', b'z'), None)
  assert_true(
    @verified_core.bytes_match_range_verified(text, 6, b"xabrx", 1, 4),
  )
  assert_false(
    @verified_core.bytes_match_range_verified(text, 6, b"xazrx", 1, 4),
  )
  assert_true(@verified_core.is_valid_ascii_verified(text))
  assert_false(@verified_core.is_valid_ascii_verified(b"hello\x80world"))
  assert_false(@verified_core.is_valid_ascii_verified(b"\xff"))
}
