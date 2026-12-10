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
    updating `head`/`tail` before `buf.unsafe_set`/`unsafe_get` brought
    `sliding_window_1000` to **`1.04 µs`** (**1.97×** faster than `core/deque`)
    and `push_pop_1000` to **`1.07 µs`** (**1.58×** faster than `core/deque`).
  - **`wasm` & `wasm-gc`**: Single-field updates reach **`2.18 µs`** (`3.30×`)
    on `wasm` and **`1.29 µs`** (`5.44×`) on `wasm-gc` for `push_pop_1000`.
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
    kept `native` `append_to_1024` at **`29.60 ns`** (~`34.6 GB/s`) and
    `read_until_into_512` at **`52.12 ns`**.
  - **Cross-wrap `@memscan` dispatch**: `find_byte`, `find_byte2`, `find_any`,
    `count_byte`, and `is_valid_ascii` scan at most two contiguous physical
    views with zero copies, inheriting `V128` 32-byte SIMD on `wasm`/`native`
    (`108.45 ns` on `native`, `153.77 ns` on `wasm` — **17.3×–36.7×** faster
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
    which `moonc-prove 1.0.0-rc2` (`[4207]`) does not yet allow inside
    contracted methods. Both types are verified by whitebox `0x7FFF_FFFF`
    signed wrap-around tests, differential fuzz suites across power-of-two and
    non-power-of-two capacities, and 100% line coverage across the 4 targets.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc2+ca74ebe6d`, `moon bench -p ihb2032/tervyx/ring --target all --release`.

### `RingBuf[Int32]` vs `core/deque`

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_ring_buf_sliding_window_1000` | `6.16 µs` | `1.15 µs` | `2.25 µs` | `1.04 µs` |
| `bench_core_deque_sliding_window_1000` | `6.90 µs` | `2.05 µs` | `3.08 µs` | `2.05 µs` |
| `bench_ring_buf_push_pop_1000` | `2.18 µs` | `1.29 µs` | `2.40 µs` | `1.07 µs` |
| `bench_core_deque_push_pop_1000` | `7.19 µs` | `7.02 µs` | `2.74 µs` | `1.69 µs` |
| `bench_ring_buf_random_get_1000` | `1.64 µs` | `1.56 µs` | `1.60 µs` | `1.11 µs` |
| `bench_core_deque_random_get_1000` | `3.26 µs` | `1.53 µs` | `2.04 µs` | `1.07 µs` |
| `bench_ring_buf_append_to_256` | `57.03 ns` | `35.94 ns` | `404.14 ns` | `29.11 ns` |
| `bench_core_deque_to_array_256` | `652.71 ns` | `352.84 ns` | `531.64 ns` | `233.13 ns` |
| `bench_ring_buf_each_256` | `145.72 ns` | `138.70 ns` | `203.93 ns` | `95.15 ns` |
| `bench_core_deque_each_256` | `1.27 µs` | `1.23 µs` | `909.71 ns` | `482.99 ns` |

### `ByteRing` vs `core/buffer` & Naive Ring Scan

| Benchmark | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_byte_ring_stream_write_read_4096` | `404.45 ns` | `294.01 ns` | `9.87 µs` | `241.28 ns` |
| `bench_core_buffer_write_reset_4096` | `923.38 ns` | `566.72 ns` | `33.85 µs` | `350.56 ns` |
| `bench_byte_ring_find_byte_wrapped_4096` | `153.77 ns` | `1.15 µs` | `1.36 µs` | `108.45 ns` |
| `bench_byte_ring_find_byte_naive_4096` | `5.64 µs` | `3.26 µs` | `3.10 µs` | `1.88 µs` |
| `bench_byte_ring_read_until_into_512` | `83.03 ns` | `200.50 ns` | `1.81 µs` | `52.12 ns` |
| `bench_byte_ring_write_overwrite_4096` | `224.81 ns` | `227.78 ns` | `4.90 µs` | `107.09 ns` |
| `bench_byte_ring_append_to_1024` | `48.58 ns` | `38.76 ns` | `1.46 µs` | `29.60 ns` |

### Takeaways & Guidance

- **`RingBuf`**: Beats `core/deque` across the 4 targets on sliding windows
  (**1.12×–1.97×**), bounded push/pop (**1.14×–5.44×**), contiguous `each`
  (**4.46×–8.87×**, down to `95.15 ns` on `native` and `145.72 ns` on `wasm`),
  and bulk `append_to` (**1.32×–11.45×**).
- **`ByteRing`**: Beats `core/buffer` on 4 KiB streaming write/read cycles
  across the 4 targets (`js` **3.43×**, `wasm` **2.28×**, `wasm-gc` **1.93×**,
  `native` **1.45×**); cross-wrap `find_byte` beats naive circular indexing by
  **36.7×** on `wasm`, **17.3×** on `native` (`108.45 ns`), **2.83×** on
  `wasm-gc`, and **2.28×** on `js`; 512 B end-to-end write + delimiter scan +
  frame extract (`read_until_into`) runs in **`52.12 ns`** on `native` and
  **`83.03 ns`** on `wasm`.
