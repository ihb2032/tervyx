# `ihb2032/tervyx/memscan` — `V128` SIMD 字节与子串扫描

## 1. 定位、跨语言选型与取舍

词法分析、HTTP/JSON/CSV 分隔符查找、UTF-8/ASCII 校验以及日志子串检索，本质上都是对 `BytesView` 的线性内存扫描。逐字节标量循环在现代 CPU 与 Wasm SIMD 上只能发挥极小一部分吞吐。`ihb2032/tervyx/memscan` 提供跨后端的 SIMD 加速扫描原语：

- **吸收的跨语言长处**：
  - **Rust (`memchr` crate)**：提供 `@memscan.find_byte`、`@memscan.rfind_byte`、`@memscan.find_byte2`、`@memscan.find_byte3`、`@memscan.count_byte` 以及首尾字节 SIMD 过滤的 `@memscan.find_bytes`（先用 `V128` 同时比对 `needle[0]` 与 `needle[n-1]` 的偏移对齐字节，仅在双端命中时才验证内部区间）。
  - **.NET (`System.Buffers.SearchValues<byte>`)**：提供 `@memscan.SearchValues`，预编译字节集合查找表与 4-bit Nibble-LUT 向量掩码，通过 `v128_swizzle` 在单条 16 字节向量步骤内对任意字节集合执行 `@memscan.SearchValues::find_any` 与 `@memscan.SearchValues::find_any_except`。
  - **Go (`Append`-into-dst)**：提供 `@memscan.find_all_byte_into`，直接将匹配下标按序追加到调用方复用缓冲区 `Array[Int32]`，消除中间数组分配。
  - **SIMD ASCII 校验**：`@memscan.find_non_ascii` 与 `@memscan.is_valid_ascii` 利用 `v128_bitmask` 提取 16 字节最高位（`0x80`），单指令检查 16 字节。
- **放弃的替代方案**：
  - 未为子串查找实现复杂的 Two-Way 或 Boyer-Moore 跳跃表：在典型短中长度模式串（2–64 字节）下，首尾字节双 SIMD 过滤的分支预测与吞吐更优，且零预处理堆分配。

## 2. MoonBit 数据布局、多后端适配与性能权衡

- **按目标拆分编译**：
  - `wasm`、`wasm-gc`、`native`：编译 `memscan/memscan_simd.mbt`，调用 `internal/simd_probe` 中的 `V128` 16 字节加载（`v128_load_u8x16`）、比较、位掩码提取（`bitmask`）与 `ctz` 首匹配定位；尾部不足 16 字节回落到紧凑标量循环。
  - `js`：编译 `memscan/memscan_js.mbt`（零 `V128` 依赖），采用直接索引的紧凑标量循环与 256 字节查找表。
- **`SearchValues` Nibble-LUT 实现**：在 SIMD 后端中，每个字节按低 4 位（`lo_nibble = b & 0x0F`）与高 4 位（`hi_nibble = b >> 4`）拆分为两张 16 字节 `V128` 位图；匹配集合通过 8 个位通道分区编码，使任意 256 字节子集在 SIMD 后端均可常量时间查表，仅需两次 `swizzle` 与一次按位与即可批量过滤 16 字节。
- **后端实情**：在 `wasm` 与 `native` 上，`V128` 直接映射为底层 SIMD 指令（SSE/AVX2/NEON/Wasm SIMD），吞吐可达 **15–19 GB/s**；在 `wasm-gc` 上因当前运行时对对象数组的 `V128` 访存仍有额外边界/拆箱开销，加速比约为 **1.5×–2.5×**；在 `js` 后端退化为标量循环，仍与手写标量循环持平或略优。

## 3. 核心不变量、差分测试与形式化验证

- **Why3/Z3 形式化验证（`internal/verified_core`）**：
  - `@verified_core.bytes_match_range_verified`：由 `memscan` 的 `find_bytes` 内部校验路径**直接调用**，Z3 证明其返回值精确等价于 `∀ j, start <= j < stop → haystack[pos + j] == needle[j]` 且绝无越界访存。
  - `@verified_core.find_byte_verified`、`@verified_core.rfind_byte_verified`、`@verified_core.find_byte2_verified`、`@verified_core.find_byte3_verified`、`@verified_core.is_valid_ascii_verified`：Z3 证明了**最前性**（最小匹配下标）、**最后性**（最大匹配下标）、**完备性**（返回 `None` 当且仅当全局无匹配）与**循环终止性**。
- **SIMD 与形式化参考核的差分等价测试**：`memscan/memscan_wbtest.mbt` 在长度 `0..=66`（跨越 1、2、3、4 个 16 字节向量边界）以及非对齐子切片（`bytes[3:len - 1]`）与全位置非 ASCII 注入下，逐一断言 `@memscan` SIMD/JS 实现与 `@verified_core` 验证核返回值完全一致。

## 4. 四后端同机 `--release` 基准测试

测试环境：GitHub Actions `ubuntu-latest` (x86_64)，MoonBit `1.0.0-rc1+3c0520448`，`moon bench -p ihb2032/tervyx/memscan --target all --release`（run `47529014466`）。

| 基准项（4096 B 输入） | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_find_byte_4096_simd` | `254.12 ns` | `1.81 µs` | `2.35 µs` | `258.73 ns` |
| `bench_find_byte_4096_scalar` | `2.39 µs` | `2.78 µs` | `2.80 µs` | `1.30 µs` |
| `bench_is_valid_ascii_4096_simd` | `252.13 ns` | `1.83 µs` | `2.56 µs` | `216.63 ns` |
| `bench_is_valid_ascii_4096_scalar` | `2.38 µs` | `2.77 µs` | `2.83 µs` | `1.30 µs` |
| `bench_search_values_4096_simd` | `495.95 ns` | `1.96 µs` | `3.13 µs` | `262.62 ns` |
| `bench_search_values_4096_scalar` | `4.68 µs` | `4.81 µs` | `4.39 µs` | `2.60 µs` |
| `bench_find_bytes_4096_simd` | `702.77 ns` | `5.29 µs` | `3.84 µs` | `364.93 ns` |

### 结论与选型建议

- **`find_byte`**：`wasm` 加速 **9.4×**，`native` 加速 **5.0×**（约 `15.8 GB/s`），`wasm-gc` 加速 **1.54×**。
- **`is_valid_ascii`**：`wasm` 加速 **9.4×**，`native` 加速 **6.0×**（约 `18.9 GB/s`），`wasm-gc` 加速 **1.51×**。
- **`SearchValues::find_any`**：`wasm` 加速 **9.4×**，`native` 加速 **9.9×**，`wasm-gc` 加速 **2.45×**，`js` 加速 **1.40×**。
- 凡是对长度 `>= 16` 字节的 `BytesView` 做分隔符查找、ASCII 校验或字符集扫描，建议统一优先选用 `memscan`。
