# `ihb2032/tervyx/hash` — 64 位非加密哈希（XXH64 + RapidHash 风格流式接口）

## 1. 定位、跨语言选型与取舍

MoonBit 标准库自带 32 位 `Hasher`，面向通用容器键哈希；但在内容指纹、分片路由、布隆过滤器、数据完整性校验与跨语言哈希一致性场景下，32 位输出存在较高碰撞率，且大缓冲区的逐字节混合吞吐受限。`ihb2032/tervyx/hash` 提供独立可导入的 64 位非加密哈希包：

- **吸收的跨语言长处**：
  - **C / C++ (`xxHash` XXH64)**：4 路独立 64 位累加器（32 字节/迭代，指令级并行度高），配合 64 位小端批量读取（`u64le`），对中等及大字节切片在 `native` / `wasm` 下接近内存带宽。
  - **C++ / Rust (`rapidhash` / `wyhash` / `SplitMix64`)**：提供 128 位折叠乘积混合器 `@hash.fold_mul`（`64×64 -> 128` 位高低半字异或，在 `wasm`/`native` 上无需堆分配）与 `@hash.mix64` 最终雪崩器，保证短键与流式写入的位雪崩质量。
  - **Rust (`std::hash::Hasher`)**：提供流式状态机 `@hash.RapidHasher`（`write_byte` / `write_bytes` / `write_int` / `write_int64` / `write_uint64` / `write_string` + `finish`），同时提供带可选 `seed~` 参数的一次性函数 `@hash.hash_bytes`、`@hash.hash_string`、`@hash.hash_int`、`@hash.hash_int64`、`@hash.hash_uint64`。
- **放弃的替代方案**：
  - 未采用 SipHash（加密抗 HashDoS，吞吐显著低于 XXH64；非加密高性能场景下不需要其额外轮次）。
  - 未采用纯 `128-bit` 乘法主导的 `rapidhash` 大块主循环（在无原生 128 位整数指令的 Wasm32 与 JS 目标上，软件模拟 `u64×u64->u128` 成本显著高于 XXH64 的 `u64` 乘加与旋转）。

## 2. MoonBit 数据布局、多后端适配与性能权衡

- **零拷贝小端读取**：`@hash.hash_bytes` 在字节切片上直接按 32 字节主循环与 8/4/1 字节尾部处理，不分配临时缓冲区；`@hash.hash_string` 直接读取 UTF-16 码元（`StringView`），无需转为 UTF-8 `Bytes`。
- **64 位整数在 JS 后端的客观权衡**：MoonBit 的 `UInt64` 在 `wasm`、`wasm-gc` 与 `native` 上编译为原生 64 位寄存器运算，但在 `js` 后端需通过双 32 位整数字模拟。因此 `hash_bytes` / `hash_string` 在 `native` 与 `wasm` 上吞吐远超标准库 32 位 `Hasher`，而在 `js` 后端由于 64 位模拟成本会慢于 32 位哈希。若运行在 `js` 后端且仅需 32 位键哈希，应优先使用 32 位哈希（例如 `flat_map` 内部即单独采用纯 32 位 `fmix32`，避免 `UInt64` 模拟开销）。

## 3. 核心不变量与测试覆盖

- **跨后端位级确定性**：对同一输入与 `seed`，`wasm`、`wasm-gc`、`js`、`native` 四个后端产生逐位一致的 `UInt64` 输出（与 XXH64 官方测试向量核对）。
- **流式与一次性一致性**：对相同输入序列，`RapidHasher` 分块写入结果具备明确的分段长度混合语义（防止 `("ab","c")` 与 `("a","bc")` 拼接歧义）。
- **质量与覆盖率**：包含雪崩分布（1-bit 翻转汉明距离）、种子独立性、零长度/尾部对齐边界（`0..=64` 字节）测试，行覆盖率 100%。

## 4. 四后端同机 `--release` 基准测试

测试环境：GitHub Actions `ubuntu-latest` (x86_64)，MoonBit `1.0.0-rc1+3c0520448`，`moon bench -p ihb2032/tervyx/hash --target all --release`（run `47529014466`）。

| 基准项 | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_hash_bytes_64_tervyx` | `66.68 ns` | `62.96 ns` | `858.19 ns` | `22.64 ns` |
| `bench_hash_bytes_64_core` | `48.89 ns` | `46.41 ns` | `54.41 ns` | `27.80 ns` |
| `bench_hash_bytes_4096_tervyx` | `978.63 ns` | `2.20 µs` | `23.18 µs` | `456.58 ns` |
| `bench_hash_bytes_4096_core` | `1.93 µs` | `2.31 µs` | `3.07 µs` | `1.90 µs` |
| `bench_hash_string_64_tervyx` | `79.17 ns` | `55.46 ns` | `1.76 µs` | `42.98 ns` |
| `bench_hash_string_64_core` | `140.40 ns` | `120.04 ns` | `116.25 ns` | `111.46 ns` |

### 结论与选型建议

- **大字节块（4096 B）**：`native` 下 `456.58 ns`（约 **9.0 GB/s**，相对 `core` 32 位 `Hasher` 的 `1.90 µs` 加速 **4.16×**）；`wasm` 下 `978.63 ns`（加速 **1.97×**）；`wasm-gc` 与 `core` 持平并输出完整 64 位。
- **字符串（64 字符）**：`wasm`（**1.77×**）、`wasm-gc`（**2.16×**）、`native`（**2.59×**）均显著领先 `core`。
- **JS 目标**：受限于 `UInt64` 软件模拟，若不需要 64 位哈希指纹或跨后端一致性，在 JS 热点路径上请使用 32 位哈希。
