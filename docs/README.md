# Tervyx 设计与基准手册

`ihb2032/tervyx` 是面向 [MoonBit](https://www.moonbitlang.com/) 1.0 的零第三方依赖高性能核心扩展库。库内 6 个公开子包彼此独立导入，覆盖 `wasm`、`wasm-gc`、`js`、`native` 四个编译目标，并在各子包内部就近提供 Why3/Z3 形式化验证（`moon prove`）作为 CI 门禁。

## 跨语言设计吸收图谱

每个子包在立项时都横向对比了主流系统语言与函数式语言生态的经典实现，吸收其最契合 MoonBit 内存模型与多后端特性的核心机制：

| 来源生态 | 吸收的设计长处 | 落地模块与代表 API |
| :--- | :--- | :--- |
| **C++** (Abseil / Folly / LLVM / Boost / C++23) | SwissTable 16 字节控制元数据 + `7/8` 负载、高扇出 B-Tree、双平行数组 `std::flat_map`、内联小向量 `SmallVector`、固定上限 `static_vector` | [`flat_map`](packages/flat_map.md)、[`btree`](packages/btree.md)、[`small_vec`](packages/small_vec.md) |
| **Rust** (`memchr` / `slotmap` / `std`) | SIMD 首尾字节过滤扫描、64-bit `#valtype` 代数句柄（防 ABA）与稠密/辅助映射、`extract_if` 条件摘除 | [`memscan`](packages/memscan.md)、[`slot_map`](packages/slot_map.md)、全容器 `extract_if` |
| **.NET** (`System.Buffers.SearchValues`) | 预编译 256 字节 / 4-bit Nibble-LUT SIMD 字节集合匹配 | [`memscan`](packages/memscan.md) (`@memscan.SearchValues`) |
| **OCaml** (Jane Street `Core`) | 单次查找原子态转换 `change(k, (V?) -> V?)` 与 `update(k, (V?) -> V)` | [`flat_map`](packages/flat_map.md)、[`btree`](packages/btree.md)、[`slot_map`](packages/slot_map.md) |
| **Go** (`Append`-into-dst) | 调用方缓冲区复用的零中间分配写入接口 `append_to` / `drain_into` / `range_into` / `find_all_byte_into` | 全容器与 [`memscan`](packages/memscan.md) |
| **Java** (Agrona / `fastutil`) | 原始键类型特化，消除泛型 `Option` 装箱与 `Hash`/`Eq` 虚派发 | [`flat_map`](packages/flat_map.md) (`@flat_map.IntMap`) |
| **MoonBit + Why3/Z3** | 块式结构、`#valtype`、`V128` 分层、各子包就近 `moon prove` 定理证明 | `memscan` / `small_vec` / `slot_map` / `flat_map` / `btree` |

## 文档索引

- **统一 API 命名与语义规范**：[api_conventions.md](api_conventions.md) — 唯一权威的容器与扫描器动词词表、trait 约束与所有权边界说明。
- **在线 HTML API 参考**：<https://ihb2032.github.io/tervyx/>（由 `moon doc` 从源码 docstring 自动生成并随 `main` 自动部署）。

## 子包设计与基准报告

每个子包拥有单一权威文档，合并记录选型取舍、MoonBit 多后端布局、形式化验证不变量以及同机四后端 `--release` 基准数据：

| 子包 | 核心类型 / 能力 | 形式化验证（`moon prove`） | 设计与基准报告 |
| :--- | :--- | :--- | :--- |
| `ihb2032/tervyx/hash` | `RapidHasher`、64-bit XXH64 (`hash_bytes`/`hash_string`/`mix64`) | 确定性跨后端位宽对齐与雪崩测试 | [packages/hash.md](packages/hash.md) |
| `ihb2032/tervyx/memscan` | `V128` 字节扫描、`find_bytes`、`is_valid_ascii`、`SearchValues` | `memscan/memscan.mbt` 中 `bytes_match_inner` 直接契约证明 | [packages/memscan.md](packages/memscan.md) |
| `ihb2032/tervyx/small_vec` | `SmallVec4`、`SmallVec8`、`StaticVec`、`SmallBitSet` | `small_vec/small_bitset.mbt` 中位址/字长与容量截断直接证明 | [packages/small_vec.md](packages/small_vec.md) |
| `ihb2032/tervyx/slot_map` | `#valtype Key`、`SlotMap`、`DenseSlotMap`、`SecondaryMap` | `slot_map/key.mbt` (`Key::null`/`is_null`/`version`) 与容量截断直接证明 | [packages/slot_map.md](packages/slot_map.md) |
| `ihb2032/tervyx/flat_map` | `FlatHashMap`、`FlatHashSet`、`IntMap`、`SortedFlatMap` | `flat_map/internal/flat_map_proof` 中 `7/8` 负载与扩容终止证明 | [packages/flat_map.md](packages/flat_map.md) |
| `ihb2032/tervyx/btree` | `BTreeMap`、`BTreeSet`（最小度 8，每节点 7..15 键） | `btree/internal/btree_proof` 中节点分裂 INV2 平衡证明 | [packages/btree.md](packages/btree.md) |

> **关于 `moonc-prove 1.0.0-rc1` 边界的说明**：本库严格只在**实际被生产代码调用的函数本身**上编写 `where { proof_require / proof_ensure }` 契约，不写平行影子副本。当前工具链存在三项已知边界：① 不支持在带契约函数中操作含 `mut` 字段的 `struct`（`[4207]`）；② 内置 Why3 前置库尚未建模可变 `Array[T]`，且包内存在持有 `Array`/`mut` 结构体的不可变 `struct` 时会产生 WhyML 前向声明顺序错误（故 `flat_map` 与 `btree` 暂放于各自包内私有子包 `internal/*_proof`）；③ `V128` SIMD 尚无 Why3 理论模型。后续工具链放开限制后，契约将直接上移至各容器方法本身。

## 四后端关键实测亮点

以下摘要均取自同一台 GitHub Actions `ubuntu-latest` (x86_64) 机器上的 `moon bench --target all --release`（MoonBit `1.0.0-rc1+3c0520448`，完整数据与基线对比见各子包报告）：

- **`memscan`（4096 B）**：`find_byte` 在 `native` 为 `258.73 ns`（相对标量 `1.30 µs` 加速 **5.0×**），`wasm` 为 `254.12 ns`（加速 **9.4×**）；`SearchValues::find_any` 在 `native` 为 `262.62 ns`（相对标量 `2.60 µs` 加速 **9.9×**）。
- **`hash`**：`hash_bytes(4096 B)` 在 `native` 为 `456.58 ns`（相对 `core` 32-bit `Hasher` 的 `1.90 µs` 加速 **4.2×**，约 `9.0 GB/s`）；`hash_string(64)` 在 `native` 加速 **2.6×**。
- **`small_vec`**：`SmallBitSet` 内联位操作在 `native` 为 `30.01 ns`（相对 `core/Map` 集合模拟的 `613.63 ns` 加速 **20.4×**），在 `wasm` 加速 **13.2×**。
- **`slot_map`**：`SlotMap::get(1000)` 在四个后端均快于 `core/Map`（**1.56×–2.50×**）；`DenseSlotMap` 碎片化遍历在四个后端均快于 `core/Map`（**1.56×–7.45×**）。
- **`flat_map`**：`IntMap` 在 `native` 的 1000 次插入为 `10.48 µs`（快于 `core/hashmap` `1.41×`），命中查询为 `3.77 µs`（快于 `FlatHashMap` `1.61×`）；`FlatHashMap` 在 `wasm` 的 1000 次插入为 `18.96 µs`（快于 `core/hashmap` `2.30×`）。
- **`btree`**：`BTreeMap` 1000 键顺序插入在四个后端均快于 `core/sorted_map`（**1.40×–2.26×**）。

## 复现基准与验证命令

```sh
# 四后端单元测试
moon test --target all

# Why3/Z3 形式化验证（需安装 Z3 4.12.6，Linux / WSL2）
moon prove

# 100% 行覆盖率分析
moon test --enable-coverage && moon coverage analyze

# 四后端 release 基准测试
moon bench --target all --release
```
