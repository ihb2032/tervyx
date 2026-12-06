# `ihb2032/tervyx/slot_map` — 代数竞技场（`SlotMap` / `DenseSlotMap` / `SecondaryMap`）

## 1. 定位、跨语言选型与取舍

游戏引擎实体系统（ECS）、图/场景节点、定时器/连接池句柄管理、AST 节点引用等场景普遍需要：**`O(1)` 增删改查 + 稳定且极轻量的句柄 + 删除后句柄自动失效（防 ABA 复用错读）+ 缓存友好的批量遍历**。若用 `Map[Int32, T]` 配合自增 ID，每次查询都要做哈希计算与冲突探测；若直接用数组下标，复用槽位会导致旧句柄静默读到新对象（ABA 问题）。`ihb2032/tervyx/slot_map` 完整引入代数竞技场家族：

- **吸收的跨语言长处**：
  - **Rust (`slotmap` crate)**：
    - `@slot_map.Key`：`#valtype` 不可变值类型（`idx : UInt32` + `ver : UInt32`），零堆分配、支持 `Eq`/`Compare`/`Hash`/`@debug.Debug`，可作为纯值句柄安全传递与存入其他容器。
    - `@slot_map.SlotMap`：平坦槽数组 + 侵入式空闲链表（`free_head`），单次数组下标 + 版本比对完成 `O(1)` 查找，支持 `insert_with_key` 构造自引用节点。
    - `@slot_map.DenseSlotMap`：在槽表外额外维护稠密紧排的 `keys_arr` / `vals_arr`，删除时使用 `swap-remove` 填补空洞，使高碎片场景下的 `O(n)` 遍历无空槽跳转。
    - `@slot_map.SecondaryMap`：面向 SoA（Structure-of-Arrays）数据导向设计的辅助属性表，直接复用主 `SlotMap` / `DenseSlotMap` 签发的 `Key`，并独立校验版本号防止陈旧写入。
  - **OCaml (`update`) / Rust (`retain`, `extract_if`) / Go (`append_to`, `drain_into`)**：三种容器统一支持单次校验原地转换 `update`、条件摘除 `extract_if` 与零中间分配批量导出 `append_to` / `drain_into`（完整词表见 [api_conventions.md](../api_conventions.md)）。
- **放弃的替代方案**：
  - 未把 `Key` 强行压缩为单 `UInt64` 位域整数并暴露裸整数转换：使用 `#valtype` 私有字段结构体既保持零堆装箱，又在类型层面阻止调用方伪造非法版本号。

## 2. MoonBit 数据布局、多后端适配与性能权衡

- **奇偶代数编码**：每个槽位的 `ver : UInt32` 约定**奇数 = 活跃**、**偶数 = 空闲**、`0U = 空键（Key::null）`。新建槽位版本为 `1U`；删除时 `ver += 1U`（变为偶数并入空闲链表）；复用空闲槽位时再次 `ver += 1U`（变为严格更大的奇数）。因此：
  - `Key::null()` 的 `ver == 0U` 永不可能匹配任何活跃槽位（`ver` 为奇数）。
  - 同槽位经删除并复用后，新旧 `Key` 的版本号严格递增，陈旧句柄在 `O(1)` 比对中必然被拒绝。
- **空洞清理与 GC 友好**：`remove` 与 `clear` 均立即将槽位值置为 `None`，确保被删对象可被 GC 及时回收。
- **`SlotMap` vs `DenseSlotMap` 选型**：
  - `SlotMap`：单层间接寻址，点查（`get`/`set`/`update`）延迟最低；若删除比例低或以点查为主，优先用 `SlotMap`。
  - `DenseSlotMap`：点查多一次稠密下标跳转，但遍历直接线性扫紧排数组，在高碎片率（例如 90% 已删除）下遍历速度远超 `SlotMap` 与 `core/Map`。

## 3. 核心不变量与形式化验证

- **Why3/Z3 形式化验证（直接位于 `slot_map/key.mbt`、`slot_map/slot_map.mbt` + `slot_map/proof.mbtp`，`proof_enabled = true`）**：
  - `Key::null`、`Key::is_null`、`Key::version`：直接写在公开方法上的契约由 Z3 证明空键哨兵属性（`ver == 0U && idx == 0U`）与版本观测一致性。
  - `clamp_nonneg`：由 `SlotMap`、`DenseSlotMap`、`SecondaryMap` 构造器**直接调用**，Z3 证明负数 `capacity` 安全截断为 `0`。
  - 边界说明：`SlotMap`、`DenseSlotMap`、`SecondaryMap` 含 `mut` 字段且使用 `Array[Slot[T]]`（`moonc-prove 1.0.0-rc1` 尚不支持 `mut` 结构体字段与可变 `Array`），故其奇偶代数生命周期与 ABA 拒绝行为通过全边界单元测试与 100% 行覆盖率验证。
- **测试覆盖**：覆盖全生命周期增删复用、陈旧 `Key` 拒绝、`Key::null()` 边界、跨 `SlotMap`/`SecondaryMap` 同步一致性、高碎片率 `DenseSlotMap` `swap-remove` 一致性与 100% 行覆盖率。

## 4. 四后端同机 `--release` 基准测试

测试环境：GitHub Actions `ubuntu-latest` (x86_64)，MoonBit `1.0.0-rc1+3c0520448`，`moon bench -p ihb2032/tervyx/slot_map --target all --release`（run `47529014466`）。

| 基准项 | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_slot_map_lookup_1000` | `3.48 µs` | `2.55 µs` | `3.51 µs` | `1.33 µs` |
| `bench_core_map_int_lookup_1000` | `8.58 µs` | `4.85 µs` | `5.49 µs` | `3.33 µs` |
| `bench_dense_slot_map_iter_fragmented_1000` | `2.66 µs` | `2.21 µs` | `1.28 µs` | `1.59 µs` |
| `bench_slot_map_iter_fragmented_1000` | `6.20 µs` | `3.13 µs` | `3.05 µs` | `2.09 µs` |
| `bench_core_map_iter_fragmented_1000` | `19.83 µs` | `3.44 µs` | `2.55 µs` | `6.12 µs` |

### 结论与选型建议

- **1000 次随机点查**：`SlotMap` 在**全部四个后端**均大幅领先 `core/Map[Int32, V]`：**`native` 2.50×、`wasm` 2.47×、`wasm-gc` 1.90×、`js` 1.56×**。
- **高碎片率遍历**：`DenseSlotMap` 在**全部四个后端**均最快：**`wasm` 相对 `core/Map` 快 7.45×、`native` 快 3.85×、`js` 快 1.99×、`wasm-gc` 快 1.56×**。
- 凡是需要“句柄 + 防悬挂/防 ABA + 高频点查或遍历”的对象表与 ECS 场景，`slot_map` 在四个后端都是比 `Map[Int32, T]` 更优的选择。
