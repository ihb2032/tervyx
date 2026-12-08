// V8-friendly `String` vs `StringView` equality for `js`.
//
// On JS engines, `StringView::equal` iterates code-unit by code-unit with
// `charCodeAt`, whereas `view.to_owned()` slices a zero-copy V8 `SlicedString`
// and compares via native C++ `===`.

///|
#inline
fn str_eq_view(stored : String, view : StringView) -> Bool {
  stored.length() == view.length() && stored == view.to_owned()
}
