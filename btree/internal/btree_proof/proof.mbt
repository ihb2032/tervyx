// Colocated package-private formal proof kernel called directly by
// `ihb2032/tervyx/btree` (`Node::split_overfull`). Isolated under
// `btree/internal/btree_proof` because `moonc-prove 1.0.0-rc1` currently emits
// immutable structs referencing `Array`/`BTreeMap` (`Node`, `BTreeSet`) before
// their opaque WhyML type declarations when `proof_enabled = true` is set on
// `btree`.

///|
/// Computes the left/right key counts after splitting an overfull B-Tree node
/// (`max_keys + 1` keys) around median index `min_keys`, proving both halves
/// satisfy INV2 (`min_keys <= count <= max_keys`).
pub fn btree_split_counts(
  min_keys : Int32,
  max_keys : Int32,
) -> (Int32, Int32) where {
  proof_require: min_keys >= 1,
  proof_require: max_keys == min_keys * 2 + 1,
  proof_ensure: res => btree_split_ok(min_keys, max_keys, res),
} {
  let left = min_keys
  let right = max_keys - min_keys
  (left, right)
}
