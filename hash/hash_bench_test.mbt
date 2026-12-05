///|
fn make_bench_bytes(n : Int32) -> Bytes {
  Bytes::from_array(
    FixedArray::makei(n, fn(i) { ((i * 31 + 7) & 0xFF).to_byte() }),
  )
}

///|
test "bench_hash_bytes_64_tervyx" (b : @bench.T) {
  let data = make_bench_bytes(64)
  b.bench(fn() { b.keep(@hash.hash_bytes(data)) })
}

///|
test "bench_hash_bytes_64_core" (b : @bench.T) {
  let data = make_bench_bytes(64)
  b.bench(fn() { b.keep(data.hash()) })
}

///|
test "bench_hash_bytes_4096_tervyx" (b : @bench.T) {
  let data = make_bench_bytes(4096)
  b.bench(fn() { b.keep(@hash.hash_bytes(data)) })
}

///|
test "bench_hash_bytes_4096_core" (b : @bench.T) {
  let data = make_bench_bytes(4096)
  b.bench(fn() { b.keep(data.hash()) })
}

///|
test "bench_hash_string_64_tervyx" (b : @bench.T) {
  let s = "tervyx_high_performance_core_extension_library_for_moonbit_01234"
  b.bench(fn() { b.keep(@hash.hash_string(s)) })
}

///|
test "bench_hash_string_64_core" (b : @bench.T) {
  let s = "tervyx_high_performance_core_extension_library_for_moonbit_01234"
  b.bench(fn() { b.keep(s.hash()) })
}
