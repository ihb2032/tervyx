///|
fn make_scan_buf(n : Int32) -> Bytes {
  let arr = FixedArray::make(n, b'a')
  arr[n - 1] = b'\n'
  Bytes::from_array(arr)
}

///|
fn naive_scan_byte(bs : BytesView, target : Byte) -> Int32? {
  for i in 0..<bs.length() {
    if bs.unsafe_get(i) == target {
      return Some(i)
    }
  }
  None
}

///|
fn naive_scan_ascii(bs : BytesView) -> Bool {
  for i in 0..<bs.length() {
    if (bs.unsafe_get(i).to_int() & 0x80) != 0 {
      return false
    }
  }
  true
}

///|
fn naive_scan_json_delim(bs : BytesView) -> Int32? {
  for i in 0..<bs.length() {
    let b = bs.unsafe_get(i)
    if b == b'"' || b == b'\\' || b == b'\r' || b == b'\n' {
      return Some(i)
    }
  }
  None
}

///|
test "bench_find_byte_4096_simd" (b : @bench.T) {
  let buf = make_scan_buf(4096)
  b.bench(fn() { b.keep(@memscan.find_byte(buf, b'\n')) })
}

///|
test "bench_find_byte_4096_scalar" (b : @bench.T) {
  let buf = make_scan_buf(4096)
  b.bench(fn() { b.keep(naive_scan_byte(buf, b'\n')) })
}

///|
test "bench_is_valid_ascii_4096_simd" (b : @bench.T) {
  let buf = make_scan_buf(4096)
  b.bench(fn() { b.keep(@memscan.is_valid_ascii(buf)) })
}

///|
test "bench_is_valid_ascii_4096_scalar" (b : @bench.T) {
  let buf = make_scan_buf(4096)
  b.bench(fn() { b.keep(naive_scan_ascii(buf)) })
}

///|
test "bench_search_values_4096_simd" (b : @bench.T) {
  let buf = make_scan_buf(4096)
  let sv = @memscan.SearchValues::from_bytes(b"\"\\\r\n")
  b.bench(fn() { b.keep(sv.index_of_any(buf)) })
}

///|
test "bench_search_values_4096_scalar" (b : @bench.T) {
  let buf = make_scan_buf(4096)
  b.bench(fn() { b.keep(naive_scan_json_delim(buf)) })
}

///|
test "bench_find_bytes_4096_simd" (b : @bench.T) {
  let arr = FixedArray::make(4096, b'a')
  arr[4090] = b't'
  arr[4091] = b'e'
  arr[4092] = b'r'
  arr[4093] = b'v'
  arr[4094] = b'y'
  arr[4095] = b'x'
  let buf = Bytes::from_array(arr)
  b.bench(fn() { b.keep(@memscan.find_bytes(buf, b"tervyx")) })
}
