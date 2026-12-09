///|
test "slot_grow_cap clamps safely at SLOT_MAX_CAP without Int32 overflow" {
  assert_eq(slot_grow_cap(0), 8)
  assert_eq(slot_grow_cap(8), 16)
  assert_eq(slot_grow_cap(SLOT_MAX_CAP / 2), SLOT_MAX_CAP)
  assert_eq(slot_grow_cap(SLOT_MAX_CAP), SLOT_MAX_CAP)
}
