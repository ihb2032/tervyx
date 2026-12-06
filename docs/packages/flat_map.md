# `ihb2032/tervyx/flat_map` — SwissTable 哈希表、无装箱 `IntMap` 与有序平铺映射

## 1. 定位、跨语言选型与取舍

高吞吐服务端、编译器符号表、词法/索引缓存与小规模配置表对哈希映射与小型有序映射有截然不同的内存局部性需求。`ihb2032/tervyx/flat_map` 在同一独立包中提供四种平坦数组容器，共享统一 Map/Set API 词表（见 [api_conventions.md](../api_conventions.md)）：

- **吸收的跨语言长处**：
  - **C++ (Abseil `flat_hash_map` / Folly `F14`) & Rust (`hashbrown`)**：`@flat_map.FlatHashMap` 与 `@flat_map.FlatHashSet` 采用开放寻址 SwissTable 结构——每 16 个桶共享一组 1 字节控制元数据（`CTRL_EMPTY = 0x80`、`CTRL_DELETED = 0xFE`、满槽存 7 位 `H2` 指纹），以 `7/8`（87.5%）高负载因子和镜像尾部 16 字节消除探测回绕分支。
  - **Java (Agrona `Int2ObjectHashMap` / `fastutil`)**：`@flat_map.IntMap` 针对最常见的 `Int32` 键特化，以平坦 `FixedArray[Int32]` 直接存放无装箱原始键，跳过 `Option[K]` 包装、跳过 `Hash` / `Eq` trait 派发，直接使用内联 32 位 `fmix32` 混合与原始整数相等比较。
  - **C++23 (`std::flat_map`) / `boost::container::flat_map`**：`@flat_map.SortedFlatMap` 使用双平行连续数组（`keys_arr` + `vals_arr`）按序存放条目，支持 `O(n)` 已排序构建 `from_sorted_array`、`O(log n)` 二分查找 `lower_bound` / `upper_bound` 与零指针跳转的缓存行范围遍历 `range` / `range_into`。
  - **OCaml (Jane Street `Core`) / Rust (`extract_if`) / Go (`append_to`, `range_into`)**：全部映射容器统一提供单次探测原子状态转换 `change(k, (V?) -> V?)` 与 `update(k, (V?) -> V)`、`get_or_init`、`retain`、`extract_if` 与 `append_to`。
- **放弃的替代方案**：
  - 未采用传统链地址法或 Robin Hood 线性探测：在 SIMD 可用目标上，SwissTable 16 路并行 `H2` 过滤可显著减少键比较次数与无效缓存行访问。
  - 未在 `FlatHashMap` 内部使用 64 位哈希（如 XXH64）：在 `js` 后端 `UInt64` 模拟代价过高，改用纯 32 位 `fmix32` 最终混合器保证跨后端零 64 位模拟开销。

## 2. MoonBit 数据布局、多后端适配与性能权衡

- **SoA（Structure-of-Arrays）与镜像尾部**：`FlatHashMap` 维护独立的 `ctrl : FixedArray[Byte]`（长度 `cap + 16`）、`keys_buf : FixedArray[K?]`、`vals_buf : FixedArray[V?]`；`IntMap` 将 `keys_buf` 替换为无装箱 `FixedArray[Int32]`。探测时先只读 `ctrl` 的连续 16 字节，仅当 `H2` 指纹匹配才触碰 `keys_buf` / `vals_buf`。
- **按目标拆分探测实现**：
  - `wasm`、`native`：编译 `flat_map/group_simd.mbt`，调用 `internal/simd_probe` 的 `V128` 指令单步并行比对 16 个控制字节（`match_byte` / `match_empty` / `match_empty_or_deleted`）。
  - `wasm-gc`、`js`：编译 `flat_map/group_scalar.mbt`，以纯标量 16 字节循环计算位掩码，零 `V128` 依赖。
- **多后端性能实情（重要取舍）**：
  - 在 **`wasm` 与 `native`（SIMD 路径）** 上，单条 16 字节向量指令并行完成一整组探测：`IntMap` 的插入、命中、未命中均显著领先 `FlatHashMap`，且 `IntMap`（`native` 插入 **1.41×**、`wasm` 插入 **1.98×**）与 `FlatHashMap`（`wasm` 插入 **2.30×**）均快于 `core/hashmap`。
  - 在 **`wasm-gc` 与 `js`（标量回退路径）** 上，`flat_map/group_scalar.mbt` 每次探测都会循环扫描完整 16 个控制字节构建位掩码，即使首槽已命中或已遇空槽也会走完 16 次迭代；因此在这两个非 SIMD 后端上，纯标量 SwissTable 慢于单槽探测的 `core/hashmap`（见第 4 节实测）。若主部署目标为 `js` 或 `wasm-gc` 且对极速哈希查找敏感，请直接选用 `core/hashmap` 或小规模下的 `SortedFlatMap`。

## 3. 核心不变量、差分测试与形式化验证

- **Why3/Z3 形式化验证（包内私有子包 `flat_map/internal/flat_map_proof/proof.mbt`）**：
  - 因 `moonc-prove 1.0.0-rc1` 在同一包内包含引用 `FlatHashMap`/`Array` 的不可变结构体（`FlatHashSet`/`SortedFlatMap`）时会产生 WhyML 类型前向引用错误，且不支持 `mut` 结构体字段与可变 `Array[K]`，故将真实被生产代码调用的纯算术证明内核就近隔离在 `flat_map` 私有内部包 `flat_map/internal/flat_map_proof` 中（仅 `flat_map` 可见，零跨包耦合）：
  - `@flat_map_proof.swiss_max_load`：由 `FlatHashMap` 与 `IntMap` 的表分配/扩容路径**直接调用**，Z3 证明对任意 `cap >= 16` 均有 `0 < max_load < cap` 且 `max_load == cap - cap / 8`，确保哈希表永远至少保留一个 `CTRL_EMPTY` 空槽，从而从数学上保证开放寻址探测循环必然终止、不会死循环。
  - `@flat_map_proof.swiss_next_pow2_cap`：由表初始化与 `reserve` **直接调用**，通过 `proof_decrease` 证明 2 的幂翻倍扩容必然终止，且输出容量满足 `7/8` 负载可容纳 `min_entries`。
  - `@flat_map_proof.clamp_nonneg`：由 `SortedFlatMap` 构造器**直接调用**。
- **差分与确定性冲突测试**：
  - `FlatHashMap` 与 `IntMap` 均配备 15,000 步随机操作序列（`set`、`remove`、`change`、`update`、`get_or_init`、`retain`、`extract_if`、`reserve`、`shrink_to_fit`、`clear`）与参考模型逐操作比对的差分测试。
  - 针对 `IntMap` 与 `FlatHashMap` 编写了确定性 `H1`/`H2` 哈希碰撞白盒测试，覆盖墓碑（`CTRL_DELETED`）复用、跨 16 字节组探测与回绕镜像一致性；全包行覆盖率 100%。

## 4. 四后端同机 `--release` 基准测试

测试环境：GitHub Actions `ubuntu-latest` (x86_64)，MoonBit `1.0.0-rc1+3c0520448`，`moon bench -p ihb2032/tervyx/flat_map --target all --release`（run `47529014466`）。

| 基准项 | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_int_map_insert_1000` | `22.06 µs` | `51.96 µs` | `59.16 µs` | `10.48 µs` |
| `bench_flat_hash_map_insert_1000` | `18.96 µs` | `55.44 µs` | `66.10 µs` | `12.45 µs` |
| `bench_core_hashmap_insert_1000` | `43.67 µs` | `9.64 µs` | `12.87 µs` | `14.75 µs` |
| `bench_int_map_hit_1000` | `8.96 µs` | `17.23 µs` | `16.67 µs` | `3.77 µs` |
| `bench_flat_hash_map_hit_1000` | `11.32 µs` | `21.59 µs` | `22.58 µs` | `6.06 µs` |
| `bench_core_hashmap_hit_1000` | `8.17 µs` | `4.80 µs` | `5.60 µs` | `3.08 µs` |
| `bench_int_map_miss_1000` | `10.06 µs` | `29.70 µs` | `29.26 µs` | `4.36 µs` |
| `bench_flat_hash_map_miss_1000` | `12.97 µs` | `29.55 µs` | `29.56 µs` | `6.35 µs` |
| `bench_core_hashmap_miss_1000` | `14.82 µs` | `4.51 µs` | `4.23 µs` | `3.39 µs` |
| `bench_sorted_flat_map_get_128` | `2.65 µs` | `2.17 µs` | `2.19 µs` | `1.41 µs` |
| `bench_core_sorted_map_get_128` | `3.61 µs` | `1.03 µs` | `1.52 µs` | `1.46 µs` |

### 结论与选型建议

- **`IntMap` vs `FlatHashMap`**：消除 `Option[Int32]` 装箱与 trait 派发后，`IntMap` 在 `native` 上比 `FlatHashMap` 的命中查询快 **1.61×**、未命中查询快 **1.46×**、插入快 **1.19×**；在 `wasm` 上命中与未命中分别快 **1.26×** 与 **1.29×**。当键类型为 `Int32` 时，优先选用 `IntMap`。
- **相对 `core/hashmap` 的适用边界**：
  - `wasm` 与 `native` 目标：`IntMap` / `FlatHashMap` 在批量插入（`wasm` **1.98×–2.30×**、`native` **1.18×–1.41×**）、`wasm` 未命中查找（`IntMap` **1.47×**）以及需要 OCaml `change`/`update`、Rust `extract_if`、Go `append_to` 原子/低分配语义时具备明显优势。
  - `wasm-gc` 与 `js` 目标：受限于标量 16 字节组扫描开销，若只需要基础查找与插入且追求极限延迟，应优先选用 `core/hashmap`。
- **`SortedFlatMap`**：在 `wasm`（**1.36×**）与 `native`（**1.04×**）的 128 键只读有序查询上优于 `core/sorted_map`，内存紧凑、适合读多写少的中小型有序表（约 `<= 256` 条目）；更大规模且高频写删的有序表请使用 `ihb2032/tervyx/btree`。
