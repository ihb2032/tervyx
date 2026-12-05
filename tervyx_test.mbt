///|
test "library_name" {
  assert_eq(@tervyx.library_name(), "tervyx")
}

///|
test "bench_library_name" (b : @bench.T) {
  b.bench(fn() { b.keep(@tervyx.library_name()) })
}
