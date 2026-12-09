# `ihb2032/tervyx/ring` — Fixed-Capacity Circular Buffers (`RingBuf` & `ByteRing`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

`moonbitlang/core/deque` and `moonbitlang/core/buffer` grow dynamically on
demand. Many systems workloads instead require a strict capacity ceiling with
zero post-init reallocation: telemetry sliding windows, bounded queues,
streaming protocol framing, and rolling byte logs. `ihb2032/tervyx/ring`
provides `@ring.RingBuf` and `@ring.ByteRing`, aligned with the unified
Sequence & Buffer vocabulary ([api_conventions.md](../api_conventions.md)):

- **Cross-language design influences**:
  - **Linux `kfifo` / LMAX Disruptor / Java Agrona (`RingBuffer`)**: stores
    monotonic 32-bit `head` and `tail` counters over a power-of-two backing
    array (`mask = phys_cap - 1`). Logical length is `tail - head` in
    two's-complement arithmetic, decoupling pushes (write `tail`) from pops
    (write `head`) and replacing branchy wrap checks with single `idx & mask`
    instructions.
  - **C++ (`boost::circular_buffer`) & Python (`collections.deque(maxlen)`)**:
    first-class `push_overwrite`, `push_overwrite_front`, and
    `ByteRing::write_overwrite` evict oldest items in `O(1)` (or two blits).
  - **Rust (`ringbuf` / `VecDeque::as_slices` / `extract_if`)**: bounded
    back-pressure, zero-copy dual-slice `RingBuf::as_views`, and in-place
    `retain` / `extract_if`.
  - **Go (`bufio` + `Append`-into-dst)**: `ByteRing` offers two-segment native
    bulk blits (`write_bytes`, `read_into`, `peek_into`, `read_until_into`,
    `append_to`, `drain_into`) plus zero-copy cross-wrap `@memscan` framing
    (`find_byte`, `find_byte2`, `find_any`, `count_byte`, `is_valid_ascii`,
    `read_until`).
- **Soundness & tradeoffs**:
  - Rounding physical capacity up to the next power of two can allocate up to
    `< 2×` slots for non-power-of-two bounds while guaranteeing branchless
    bitmask indexing and strict logical enforcement at `capacity()`.
  - Because `Bytes` is immutable in MoonBit, `ByteRing` avoids exposing raw
    mutable backing storage as escaping `BytesView`s; transient zero-copy
    views stay strictly confined inside read-only `@memscan` helpers, while
    owned exports (`to_bytes`, `read_bytes`, `read_until`) allocate once and
    populate via at most two native blits.

## 2. MoonBit Data Layout & Multi-Backend Optimization

- **`RingBuf[T]` (`UninitializedArray[T]`)**:
  - **`native` (x86-64 / Zen 4)**: Under `(head, len)`, storing 32-bit `head`
    and immediately loading `buf[head]` let GCC fold `movslq 0x10(%rax), %r8`,
    causing a store-to-load forwarding stall (~`2.02 µs`–`2.09 µs` per 1000
    ops). Switching to monotonic `(head, tail)` with `head & mask` indexing and
    updating `head`/`tail` before `buf.unsafe_set`/`unsafe_get` halved both
    `sliding_window_1000` and `push_pop_1000` to **`1.00 µs`** (**1.79×** and
    **1.52×** faster than `core/deque`).
  - **`wasm` & `wasm-gc`**: Single-field updates reach **`1.99 µs`** (`3.73×`)
    on `wasm` and **`1.28 µs`** (`5.33×`) on `wasm-gc` for `push_pop_1000`.
  - **`js`**: Signed `Int32` two's-complement arithmetic avoids `BigInt` and
    unsigned coercion overhead on V8, beating `core/deque` across the 5
    benchmark workloads.
  - **Contiguous bulk export & exception safety**: `ring_first_len` returns a scalar `Int32` (no
    tuple allocation); `append_to` and `drain_into` delegate to
    `dst.reserve_capacity` + `dst.append(buf.unsafe_view(...))`. `RingBuf::retain`
    and `RingBuf::extract_if` restore the circular suffix via `errdefer` if a
    predicate raises; `RingBuf::as_views` exposes live backing views that must
    not be read after subsequent mutations.
- **`ByteRing` (`FixedArray[Byte]`)**:
  - **Zero-clear bulk export**: Avoiding `dst.resize(old + n, 0)` +
    `Array::unsafe_blit_fixed` in favor of `dst.reserve_capacity` +
    `dst.append(buf[start:end])` eliminated the redundant zero-fill pass and
    sped up `native` `append_to_1024` by **9.21×** (`248.89 ns` -> **`27.02 ns`**,
    ~`37.9 GB/s`) and `read_until_into_512` by **3.33×** (`166.41 ns` ->
    **`50.02 ns`**).
  - **Cross-wrap `@memscan` dispatch**: `find_byte`, `find_byte2`, `find_any`,
    `count_byte`, and `is_valid_ascii` scan at most two contiguous physical
    views with zero copies, inheriting `V128` 32-byte SIMD on `wasm`/`native`
    (`106.07 ns` on `native`, `149.63 ns` on `wasm` — **17.0×–34.9×** faster
    than naive per-byte ring indexing) and 8×/4× unrolled scalar loops on
    `wasm-gc`/`js`.

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`ring/ring_common.mbt` + `ring/proof.mbtp`, `proof_enabled = true`, 6 proved goals)**:
  - `clamp_ring_cap`: proves `0 <= res <= 536870912` (`2^29`), preserving
    in-range capacities verbatim while preventing signed 32-bit overflow.
  - `ring_phys_cap`: iterative power-of-two sizing loop proving `phys_cap == 0`
    for `cap <= 0` and exact `ring_is_pow2(phys_cap)` with
    `cap <= phys_cap <= 536870912` (`2^29`) otherwise.
  - `ring_first_len` & `lemma ring_segments_partition`: proves `0 <= first <= len`,
    `head + first <= phys_cap`, and `len - first <= head`, guaranteeing both
    physical segments partition the live range and stay strictly in bounds.
  - `clamp_range_len`: proves caller-supplied `(offset, len)` slices in
    `ByteRing::peek_into` / `ByteRing::read_into` satisfy `0 <= res` and
    `offset + res <= dst.length()`.
  - `ring_overwrite_drop`: proves exact discarded byte counts in
    `ByteRing::write_overwrite` across non-evicting, partial-evicting, and
    `src_len >= max_cap` cases.
  - Scope note: `RingBuf` and `ByteRing` contain `mut` fields (`head`, `tail`),
    which `moonc-prove 1.0.0-rc1` (`[4207]`) does not yet allow inside
    contracted methods. Both types are verified by whitebox `0x7FFF_FFFF`
    signed wrap-around tests, differential fuzz suites across power-of-two and
    non-power-of-two capacities, and 100% line coverage across the 4 targets.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/ring --target all --release`.

### `RingBuf[Int32]` vs `core/deque`

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_ring_buf_sliding_window_1000` | `5.68 µs` | `1.13 µs` | `2.12 µs` | `1.00 µs` |
| `bench_core_deque_sliding_window_1000` | `6.37 µs` | `1.88 µs` | `2.90 µs` | `1.79 µs` |
| `bench_ring_buf_push_pop_1000` | `1.99 µs` | `1.28 µs` | `2.23 µs` | `1.00 µs` |
| `bench_core_deque_push_pop_1000` | `7.43 µs` | `6.82 µs` | `2.55 µs` | `1.52 µs` |
| `bench_ring_buf_random_get_1000` | `1.62 µs` | `1.51 µs` | `1.42 µs` | `1.07 µs` |
| `bench_core_deque_random_get_1000` | `2.96 µs` | `1.52 µs` | `1.67 µs` | `1.01 µs` |
| `bench_ring_buf_append_to_256` | `52.24 ns` | `33.91 ns` | `267.57 ns` | `27.99 ns` |
| `bench_core_deque_to_array_256` | `649.48 ns` | `348.08 ns` | `455.98 ns` | `221.71 ns` |
| `bench_ring_buf_each_256` | `388.80 ns` | `129.03 ns` | `235.19 ns` | `385.85 ns` |
| `bench_core_deque_each_256` | `1.18 µs` | `1.22 µs` | `809.24 ns` | `454.43 ns` |

### `ByteRing` vs `core/buffer` & Naive Ring Scan

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_byte_ring_stream_write_read_4096` | `381.91 ns` | `291.84 ns` | `9.13 µs` | `230.27 ns` |
| `bench_core_buffer_write_reset_4096` | `847.18 ns` | `489.24 ns` | `30.27 µs` | `312.75 ns` |
| `bench_byte_ring_find_byte_wrapped_4096` | `149.63 ns` | `1.12 µs` | `1.35 µs` | `106.07 ns` |
| `bench_byte_ring_find_byte_naive_4096` | `5.22 µs` | `3.33 µs` | `2.82 µs` | `1.80 µs` |
| `bench_byte_ring_read_until_into_512` | `76.56 ns` | `237.95 ns` | `1.38 µs` | `50.02 ns` |
| `bench_byte_ring_write_overwrite_4096` | `203.21 ns` | `218.34 ns` | `4.03 µs` | `100.00 ns` |
| `bench_byte_ring_append_to_1024` | `46.10 ns` | `33.50 ns` | `1.23 µs` | `27.02 ns` |

### Takeaways & Guidance

- **`RingBuf`**: Beats `core/deque` across the 4 targets on sliding windows
  (**1.12×–1.79×**), bounded push/pop (**1.14×–5.33×**), contiguous `each`
  (**1.18×–9.46×**), and bulk `append_to` (**1.70×–12.43×**).
- **`ByteRing`**: Beats `core/buffer` on 4 KiB streaming write/read cycles
  across the 4 targets (`js` **3.32×**, `wasm` **2.22×**, `wasm-gc` **1.68×**,
  `native` **1.36×**); cross-wrap `find_byte` beats naive circular indexing by
  **34.9×** on `wasm`, **17.0×** on `native` (`106.07 ns`), **2.97×** on
  `wasm-gc`, and **2.09×** on `js`; 512 B end-to-end write + delimiter scan +
  frame extract (`read_until_into`) runs in **`50.02 ns`** on `native` and
  **`76.56 ns`** on `wasm`.
