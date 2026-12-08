# `ihb2032/tervyx/ring` — Fixed-Capacity Circular Buffer (`RingBuf`)

## 1. Purpose, Cross-Language Selection & Tradeoffs

`moonbitlang/core/deque` is an unbounded double-ended queue that grows on demand
and uses branch-based wrap-around (`if i >= cap { i - cap } else { i }`). Many
systems workloads instead require a strict capacity ceiling with zero post-init
reallocation: telemetry sliding windows, bounded producer/consumer queues,
frame histories, and bounded event logs. `ihb2032/tervyx/ring` provides
`@ring.RingBuf`, aligned with the unified Sequence vocabulary
([api_conventions.md](../api_conventions.md)):

- **Cross-language design influences**:
  - **Linux `kfifo` / LMAX Disruptor / Java Agrona (`RingBuffer`)**: stores
    monotonic 32-bit `head` and `tail` counters over a power-of-two backing
    array (`mask = phys_cap - 1`). Logical length is `tail - head` in
    two's-complement arithmetic, decoupling `try_push_back` (writes `tail`) from
    `pop_front` (writes `head`) and replacing branchy wrap checks with single
    `idx & mask` instructions.
  - **C++ (`boost::circular_buffer`) & Python (`collections.deque(maxlen)`)**:
    first-class `push_overwrite` and `push_overwrite_front` return `Some(evicted)`
    in a single `O(1)` operation when full.
  - **Rust (`ringbuf` / `VecDeque::as_slices` / `extract_if`)**: bounded
    `try_push_back`/`try_push_front` back-pressure, zero-copy dual-slice
    `as_views()`, and in-place `retain` / `extract_if`.
  - **Go (`Append`-into-dst)**: `append_to(dst)` and `drain_into(dst)` copy up
    to two contiguous physical slices directly into a caller-owned `Array[T]`.
- **Tradeoffs**:
  - Rounding physical capacity up to the next power of two can allocate up to
    `< 2×` slots for non-power-of-two bounds (such as `capacity = 100` using
    `128` backing slots), while guaranteeing branchless bitmask indexing and
    strict logical enforcement at `capacity()`.

## 2. MoonBit Data Layout & Multi-Backend Optimization

- **Backing storage (`UninitializedArray[T]`)**: Construction allocates the
  backing buffer once in `O(1)` with zero `Option` boxing or `None`-fill loop.
  `clear()` resets `head = 0` and `tail = 0` in `O(1)` while retaining the
  fixed buffer.
- **Why monotonic `(head, tail)` beats `(head, len)` across the 4 targets**:
  - **`native` (x86-64 / Zen 4)**: Under `(head, len)`, storing 32-bit `head` and
    immediately loading `buf[head]` allowed GCC to fold `movslq 0x10(%rax), %r8`,
    triggering a store-to-load forwarding penalty (~`2.02 µs`–`2.09 µs` per 1000
    ops). Switching to monotonic `(head, tail)` with `head & mask` indexing and
    updating `head`/`tail` before `buf.unsafe_set`/`unsafe_get` cut both
    `sliding_window_1000` and `push_pop_1000` in half to **`1.00 µs`** (**1.79×**
    and **1.52×** faster than `core/deque`).
  - **`wasm` & `wasm-gc`**: Single-field updates in `try_push_back` and
    `pop_front` plus `#inline` hot methods reach **`1.99 µs`** (`3.73×` vs
    `core/deque`) on `wasm` and **`1.28 µs`** (`5.33×`) on `wasm-gc`.
  - **`js`**: Using signed `Int32` two's-complement counters avoids `BigInt` and
    unsigned coercion overhead on V8, beating `core/deque` across the 5
    benchmark workloads.
- **Contiguous bulk export & iteration (`ring_first_len`)**:
  - `ring_first_len(phys_head, len, phys_cap)` returns a scalar `Int32` (no
    tuple allocation) splitting the circular range into at most two contiguous
    slices. `append_to` and `drain_into` call `dst.reserve_capacity` followed by
    `dst.append(buf.unsafe_view(...))`, hitting native bulk blits (`27.99 ns` on
    `native`, `33.91 ns` on `wasm-gc`, `52.24 ns` on `wasm`, `267.57 ns` on
    `js`) and `each` runs wrap-free contiguous loops (**9.46×** on `wasm-gc`,
    **3.44×** on `js`, **3.03×** on `wasm`).

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`ring/ring_common.mbt` + `ring/proof.mbtp`, `proof_enabled = true`)**:
  - `clamp_ring_cap`: Z3 proves `0 <= res <= 536870912` (`2^29`), preserving
    in-range capacities verbatim while preventing signed 32-bit overflow in
    `head + len`.
  - `grow_ring_pow2` & `ring_phys_cap`: Z3 proves termination via
    `ring_grow_measure` and guarantees `phys_cap == 0` when `cap <= 0` and
    `cap <= phys_cap <= 2^30` otherwise.
  - `ring_first_len`: Z3 proves `0 <= first <= len`, `head + first <= phys_cap`,
    and `len - first <= head`, guaranteeing both physical ranges passed to
    `unsafe_view` and contiguous loops stay strictly in bounds.
  - Scope note: `RingBuf[T]` contains `mut` fields (`head`, `tail`), which
    `moonc-prove 1.0.0-rc1` (`[4207]`) does not yet allow inside contracted
    methods. Container operations are verified by whitebox `0x7FFF_FFFF`
    wrap-around tests, a 10,500-step differential fuzz suite across power-of-two
    and non-power-of-two capacities, and 100% line coverage across the 4
    targets.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/ring --target all --release`.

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

### Takeaways & Guidance

- **Sliding windows (`push_overwrite`)**: Beats `core/deque` across the 4
  backends (`native` **1.79×** at `1.00 µs`, `wasm-gc` **1.66×**, `js`
  **1.37×**, `wasm` **1.12×**).
- **Bounded queues (`try_push_back` + `pop_front`)**: Beats `core/deque` across
  the 4 backends (`wasm-gc` **5.33×**, `wasm` **3.73×**, `native` **1.52×** at
  `1.00 µs`, `js` **1.14×**).
- **Bulk export (`append_to` / `drain_into`)**: Reusing a caller-owned `Array`
  with contiguous `unsafe_view` blits beats `core/deque::to_array` by **12.43×**
  on `wasm`, **10.26×** on `wasm-gc`, **7.92×** on `native` (`27.99 ns`), and
  **1.70×** on `js`.
- **Contiguous traversal (`each`)**: Wrap-free dual-segment loops beat
  `core/deque::each` across the 4 backends (`wasm-gc` **9.46×**, `js` **3.44×**,
  `wasm` **3.03×**, `native` **1.18×**).
