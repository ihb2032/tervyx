///|
test "btree_proof split balance kernel" {
  assert_eq(@btree_proof.btree_split_counts(7, 15), (7, 8))
}
