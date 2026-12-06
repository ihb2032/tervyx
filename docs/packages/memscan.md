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
- **Multi-strategy `SearchValues` (baseline SSE2/Wasm-SIMD first, nibble-LUT fallback)**:
  - `find_byte`, `is_valid_ascii`, `find_bytes`, and `SearchValues` (for 0 bytes, 1–4 unique bytes, and contiguous byte ranges `[lo..=hi]`) rely exclusively on baseline SSE2 / Wasm-SIMD / NEON instructions (`i8x16_eq`, `i8x16_sub`, `i8x16_lt_s`, `i8x16_bitmask`) with **zero SSSE3 `i8x16_swizzle` dependency**, reaching **38.4 GB/s** on `find_byte`, **43.1 GB/s** on `is_valid_ascii`, and **21.4 GB/s** on 4-byte `SearchValues` even under default `-march=x86-64` native builds.
  - `find_byte` and `is_valid_ascii` unroll 2× (32 bytes per iteration) with a single combined `i8x16_bitmask` check per 32 bytes; `find_bytes` fuses first+last byte comparisons into one `i8x16_bitmask`.
  - General `>= 5`-byte non-range sets fall back to 4-bit nibble-LUT (`i8x16_swizzle`, full speed on Wasm/Wasm-GC/ARM64 and SSSE3-enabled native builds).

## 3. Invariants & Formal Verification

- **Colocated Why3/Z3 formal verification (`memscan/memscan.mbt` + `memscan/proof.mbtp`, `proof_enabled = true`)**:
  - `bytes_match_inner` (the live inner-range verification function called by `find_bytes`) carries direct `where { proof_require / proof_ensure }` contracts and loop invariants proved by Z3, guaranteeing exact equivalence to `∀ j, 1 <= j < nlen - 1 → haystack[pos + j] == needle[j]` and strict bounds safety.
  - Scope note: `memscan/memscan_simd.mbt` uses `V128` intrinsics, which `moonc-prove 1.0.0-rc1` does not yet model in Why3. SIMD paths are verified across the 4 backends by exhaustive boundary tests (`0..=130` bytes, misaligned subviews, non-ASCII injection at each offset) with 100% line coverage.

## 4. 4-Backend `--release` Benchmarks (WSL2 Local)

Environment: **AMD Ryzen 7 7840HS** (16 CPUs), `Linux 6.18.58.1-microsoft-standard-WSL2`,
MoonBit `v1.0.0-rc1+3c0520448`, `moon bench -p ihb2032/tervyx/memscan --target all --release`.

| Benchmark (4096 B input) | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_find_byte_4096_simd` | `145.50 ns` | `1.28 µs` | `1.85 µs` | `106.59 ns` |
| `bench_find_byte_4096_scalar` | `1.70 µs` | `2.06 µs` | `1.86 µs` | `907.13 ns` |
| `bench_is_valid_ascii_4096_simd` | `129.83 ns` | `1.29 µs` | `1.84 µs` | `95.07 ns` |
| `bench_is_valid_ascii_4096_scalar` | `1.78 µs` | `2.04 µs` | `1.86 µs` | `934.20 ns` |
| `bench_search_values_4096_simd` | `232.21 ns` | `1.31 µs` | `2.35 µs` | `191.34 ns` |
| `bench_search_values_4096_scalar` | `3.43 µs` | `3.14 µs` | `3.40 µs` | `1.83 µs` |
| `bench_find_bytes_4096_simd` | `444.07 ns` | `4.37 µs` | `2.91 µs` | `213.40 ns` |

### Takeaways & Guidance

- **`find_byte`**: **11.7×** faster on `wasm`, **8.5×** on `native` (~`38.4 GB/s`), and **1.61×** on `wasm-gc`.
- **`is_valid_ascii`**: **13.7×** faster on `wasm`, **9.8×** on `native` (~`43.1 GB/s`), and **1.58×** on `wasm-gc`.
- **`SearchValues::find_any`**: **14.8×** faster on `wasm`, **9.6×** on `native` (~`21.4 GB/s`, zero SSSE3 required), **2.40×** on `wasm-gc`, and **1.45×** on `js`.
