// Zero-allocation `String` vs `StringView` equality for `wasm`, `wasm-gc`, and
// `native` (lowers directly to native `memcmp` / bulk compare without copying).

///|
#inline
fn str_eq_view(stored : String, view : StringView) -> Bool {
  stored.length() == view.length() && stored[:] == view
}
