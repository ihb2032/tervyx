///|
#inline
fn clamp_nonneg(
  capacity : Int32,
) -> Int32 where {
  proof_ensure: res => clamp_nonneg_post(capacity, res),
} {
  if capacity < 0 {
    0
  } else {
    capacity
  }
}

///|
/// Unboxed generational handle for `SlotMap`, `DenseSlotMap`, and `SecondaryMap`.
///
/// Live keys always carry an odd, non-zero `version`; `Key::null()` has
/// `version == 0`. Every slot removal advances the slot's version past the old
/// generation, preventing ABA aliasing when a freed slot index is reused.
///
/// # Example
/// ```mbt check
/// test {
///   let k = @slot_map.Key::null()
///   assert_true(k.is_null())
///   assert_eq(k.version(), 0U)
/// }
/// ```
#derive(Eq, Compare, Hash, Debug)
#valtype
pub struct Key {
  priv idx : UInt32
  priv ver : UInt32
}

///|
/// Returns the null sentinel key, which never matches any entry in any map.
#inline
pub fn Key::null() -> Key where {
  proof_ensure: res => key_inv(res) && key_is_null(res) && res.idx == 0U,
} {
  { idx: 0U, ver: 0U, }
}

///|
/// Returns `true` if this key is the null sentinel (`version == 0`).
#inline
pub fn Key::is_null(
  self : Key,
) -> Bool where {
  proof_ensure: res => res == key_is_null(self),
} {
  self.ver == 0U
}

///|
/// Returns the underlying slot index of this key.
#inline
pub fn Key::index(self : Key) -> Int32 {
  self.idx.reinterpret_as_int()
}

///|
/// Returns the generational version tag of this key.
#inline
pub fn Key::version(
  self : Key,
) -> UInt32 where {
  proof_ensure: res => res == self.ver,
} {
  self.ver
}

///|
pub impl Default for Key with fn default() {
  Key::null()
}
