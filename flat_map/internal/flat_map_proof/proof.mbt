// Colocated package-private formal proof kernels called directly by
// `ihb2032/tervyx/flat_map`. Isolated under `flat_map/internal/flat_map_proof`
// because `moonc-prove 1.0.0-rc1` currently emits immutable structs referencing
// `FlatHashMap`/`Array` (`FlatHashSet`, `SortedFlatMap`) before their opaque
// WhyML type declarations when `proof_enabled = true` is set on `flat_map`.

///|
/// Computes the 7/8 SwissTable max load for `cap >= 16`.
///
/// Formally proved to satisfy `0 < result < cap`, guaranteeing at least one
/// `CTRL_EMPTY` slot in every table so open-addressing probe loops terminate.
pub fn swiss_max_load(
  cap : Int32,
) -> Int32 where {
  proof_require: cap >= 16,
  proof_ensure: res => swiss_max_load_ok(cap, res),
} {
  cap - cap / 8
}

///|
fn swiss_grow_cap(
  cap : Int32,
  min_entries : Int32,
) -> Int32 where {
  proof_require: cap >= 16,
  proof_require: min_entries > 0,
  proof_decrease: swiss_grow_measure(cap, min_entries),
  proof_ensure: res => next_pow2_cap_ok(min_entries, res),
} {
  if swiss_max_load(cap) >= min_entries {
    cap
  } else {
    swiss_grow_cap(cap * 2, min_entries)
  }
}

///|
/// Computes the smallest power-of-two capacity `>= 16` whose 7/8 load
/// accommodates `min_entries` (or `0` when `min_entries <= 0`).
pub fn swiss_next_pow2_cap(
  min_entries : Int32,
) -> Int32 where {
  proof_ensure: res => next_pow2_cap_ok(min_entries, res),
} {
  if min_entries <= 0 {
    0
  } else {
    swiss_grow_cap(16, min_entries)
  }
}

///|
/// Clamps a requested capacity to be non-negative (`>= 0`).
pub fn clamp_nonneg(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: res => res >= 0 && (capacity >= 0 → res == capacity),
} {
  if capacity < 0 {
    0
  } else {
    capacity
  }
}
