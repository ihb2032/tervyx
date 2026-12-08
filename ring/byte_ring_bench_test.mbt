///|
fn make_framed_payload(line_len : Int32) -> Bytes {
  let buf = Array::make(line_len, b'a')
  buf[line_len - 1] = b'\n'
  Bytes::from_array(buf)
}

///|
test "bench_byte_ring_stream_write_read_4096" (b : @bench.T) {
  let br = @ring.ByteRing(4096)
  let chunk = Bytes::make(256, b'x')
  let out = FixedArray::make(256, b'\x00')
  // Pre-offset head so writes/reads wrap across buffer end.
  ignore(br.write_bytes(Bytes::make(1024, b'p')))
  ignore(br.skip(1024))
  b.bench(fn() {
    let mut total = 0
    for _ in 0..<16 {
      total += br.write_bytes(chunk)
      total += br.read_into(out)
    }
    b.keep(total)
  })
}

///|
test "bench_core_buffer_write_reset_4096" (b : @bench.T) {
  let buf = @buffer.Buffer(capacity=4096)
  let chunk = Bytes::make(256, b'x')
  b.bench(fn() {
    let mut total = 0
    for _ in 0..<16 {
      buf.write_bytesview(chunk)
      let out = buf.to_bytes()
      total += out.length()
      buf.reset()
    }
    b.keep(total)
  })
}

///|
test "bench_byte_ring_find_byte_wrapped_4096" (b : @bench.T) {
  let br = @ring.ByteRing(4096)
  ignore(br.write_bytes(Bytes::make(2048, b'p')))
  ignore(br.skip(2048))
  let payload = make_framed_payload(4096)
  ignore(br.write_bytes(payload))
  b.bench(fn() { b.keep(br.find_byte(b'\n')) })
}

///|
test "bench_byte_ring_find_byte_naive_4096" (b : @bench.T) {
  let br = @ring.ByteRing(4096)
  ignore(br.write_bytes(Bytes::make(2048, b'p')))
  ignore(br.skip(2048))
  let payload = make_framed_payload(4096)
  ignore(br.write_bytes(payload))
  b.bench(fn() {
    let n = br.length()
    let mut found = -1
    for i in 0..<n {
      if br.peek_byte(i) == Some(b'\n') {
        found = i
        break
      }
    }
    b.keep(found)
  })
}

///|
test "bench_byte_ring_read_until_into_512" (b : @bench.T) {
  let br = @ring.ByteRing(1024)
  ignore(br.write_bytes(Bytes::make(700, b'p')))
  ignore(br.skip(700))
  let frame = make_framed_payload(512)
  let dst : Array[Byte] = Array(capacity=512)
  b.bench(fn() {
    ignore(br.write_bytes(frame))
    dst.clear()
    let ok = br.read_until_into(b'\n', dst)
    b.keep(if ok { dst.length() } else { 0 })
  })
}

///|
test "bench_byte_ring_write_overwrite_4096" (b : @bench.T) {
  let br = @ring.ByteRing(1024)
  let chunk = Bytes::make(256, b'z')
  b.bench(fn() {
    let mut dropped = 0
    for _ in 0..<16 {
      dropped += br.write_overwrite(chunk)
    }
    b.keep(dropped)
  })
}

///|
test "bench_byte_ring_append_to_1024" (b : @bench.T) {
  let br = @ring.ByteRing(1024)
  ignore(br.write_bytes(Bytes::make(600, b'p')))
  ignore(br.skip(600))
  ignore(br.write_bytes(Bytes::make(1024, b'q')))
  let dst : Array[Byte] = Array(capacity=1024)
  b.bench(fn() {
    dst.clear()
    br.append_to(dst)
    b.keep(dst.length())
  })
}
