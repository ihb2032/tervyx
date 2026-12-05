///|
/// Unboxed generational handle for `SlotMap`, `DenseSlotMap`, and `SecondaryMap`.
///
/// The `version` counter is always odd for live keys and `0` for `Key::null()`,
/// preventing ABA bugs when a freed slot index is reused.
#derive(Eq, Compare, Hash, Debug)
#valtype
pub struct Key {
  priv idx : UInt32
  priv ver : UInt32
}

///|
/// Returns the null sentinel key, which never matches any entry in any map.
pub fn Key::null() -> Key {
  Key::{ idx: 0U, ver: 0U, }
}

///|
/// Returns `true` if this key is the null sentinel (`version == 0`).
pub fn Key::is_null(self : Key) -> Bool {
  self.ver == 0U
}

///|
/// Returns the underlying slot index of this key.
pub fn Key::index(self : Key) -> Int32 {
  self.idx.reinterpret_as_int()
}

///|
/// Returns the generational version tag of this key.
pub fn Key::version(self : Key) -> UInt32 {
  self.ver
}
