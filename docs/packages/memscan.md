# `ihb2032/tervyx/memscan` — `V128` SIMD Byte & Substring Scanning

## 1. Purpose, Cross-Language Selection & Tradeoffs

Lexing, HTTP/JSON/CSV delimiter scanning, ASCII validation, and substring
search spend most of their time linearly scanning `BytesView`. Scalar
byte-by-byte loops leave wide vector lanes unused. `ihb2032/tervyx/memscan`
provides portable SIMD-accelerated scanning primitives:

- **Cross-language design influences**:
  - **Rust (`memchr` crate)**: `@memscan.find_byte`, `@memscan.rfind_byte`, `@memscan.find_byte2`, `@memscan.find_byte3`, `@memscan.count_byte`, and first+last byte SIMD-filtered `@memscan.find_bytes` (compares both `needle[0]` and `needle[n - 1]` with `V128` lanes and verifies inner bytes on dual-anchor hits).
  - **.NET (`System.Buffers.SearchValues<byte>`)**: `@memscan.SearchValues` precompiles a 256-byte lookup table and 4-bit nibble-LUT `V128` masks so arbitrary byte sets run via `v128_swizzle` in `@memscan.SearchValues::find_any` and `@memscan.SearchValues::find_any_except`.
  - **Go (`Append`-into-dst)**: `@memscan.find_all_byte_into` appends match offsets directly into a caller-owned `Array[Int32]` with zero intermediate array allocation.
  - **SIMD ASCII validation**: `@memscan.find_non_ascii` and `@memscan.is_valid_ascii` test 16 bytes per vector instruction using `i8x16_bitmask` over the high bit (`0x80`).
- **Rejected alternatives**:
  - **Two-Way / Boyer-Moore tables for `find_bytes`**: Dual-anchor `V128` filtering avoids preprocessing allocations and delivers superior branch predictability on typical short-to-medium needles (2–64 bytes).

## 2. MoonBit Data Layout & Multi-Backend Tradeoffs

- **Per-target compilation split**:
  - `wasm`, `wasm-gc`, `native`: compile `memscan/memscan_simd.mbt`, delegating 16-byte loads, comparisons, and bitmask extraction to `internal/simd_probe` (`V128`) with a tight scalar tail for trailing `< 16` bytes.
  - `js`: compiles `memscan/memscan_js.mbt` (zero `V128` dependency) using tight scalar loops and a 256-byte table for `SearchValues`.
- **Nibble-LUT SIMD & native SSSE3 caveat**:
  - `find_byte`, `rfind_byte`, `find_byte2`/`3`, `is_valid_ascii`, and `find_bytes` rely on baseline SSE2/Wasm-SIMD instructions (`pcmpeqb` + `pmovmskb`) and reach **~24–26 GB/s** on `native` and **~23 GB/s** on `wasm`.
  - `SearchValues::find_any` uses `i8x16_swizzle` (`pshufb`), which requires **SSSE3** on x86_64. On `wasm` (**9.6×**), `wasm-gc` (**2.26×**), `js` (**1.43×**), and SSSE3-enabled `native` toolchains (**~9.7×** on Linux CI), it accelerates strongly; when the local `native` C compiler builds with baseline `-march=x86-64` without `-mssse3` (as in the local WSL2 table below), `i8x16_swizzle` falls back to a 16-lane scalar helper (`19.02 µs`). Pass `-mssse3` / `-march=native` in native C flags if `SearchValues` is on a native hot path.

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`memscan/memscan.mbt` + `memscan/proof.mbtp`, `proof_enabled = true`)**:
  - `bytes_match_inner` (the live inner-range verification function called by `find_bytes`) carries direct `where { proof_require / proof_ensure }` contracts and loop invariants proved by Z3, guaranteeing exact equivalence to `∀ j, 1 <= j < nlen - 1 → haystack[pos + j] == needle[j]` and strict bounds safety.
  - Scope note: `memscan/memscan_simd.mbt` uses `V128` intrinsics, which `moonc-prove 1.0.0-rc1` does not yet model in Why3. SIMD paths are verified across the 4 backends by exhaustive boundary tests (`0..=130` bytes, misaligned subviews, non-ASCII injection at each offset) with 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/memscan --target all --release`.

| Benchmark (4096 B input) | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_find_byte_4096_simd` | `177.45 ns` | `1.32 µs` | `1.88 µs` | `165.94 ns` |
| `bench_find_byte_4096_scalar` | `1.76 µs` | `2.11 µs` | `1.88 µs` | `921.46 ns` |
| `bench_is_valid_ascii_4096_simd` | `183.57 ns` | `1.28 µs` | `1.87 µs` | `154.29 ns` |
| `bench_is_valid_ascii_4096_scalar` | `1.79 µs` | `2.04 µs` | `1.88 µs` | `920.30 ns` |
| `bench_search_values_4096_simd` | `354.40 ns` | `1.34 µs` | `2.35 µs` | `19.02 µs`* |
| `bench_search_values_4096_scalar` | `3.39 µs` | `3.03 µs` | `3.37 µs` | `1.79 µs` |
| `bench_find_bytes_4096_simd` | `474.09 ns` | `4.13 µs` | `2.91 µs` | `257.93 ns` |

*\*Default WSL2 `native` C flags omit `-mssse3`, causing `i8x16_swizzle` to run via scalar fallback; with SSSE3 enabled (e.g. GitHub Actions `ubuntu-latest`), `bench_search_values_4096_simd` runs in `209.21 ns` (~**9.7×** faster than scalar).*

### Takeaways & Guidance

- **`find_byte` & `is_valid_ascii`**: **9.8×–9.9×** faster on `wasm`, **5.6×–6.0×** on `native` (~`25–26.5 GB/s`), **1.6×** on `wasm-gc`, and on par on `js`.
- **`SearchValues::find_any`**: **9.6×** faster on `wasm`, **2.26×** on `wasm-gc`, and **1.43×** on `js` (enable `-mssse3` on native x86_64 builds for ~`10×` native throughput).
