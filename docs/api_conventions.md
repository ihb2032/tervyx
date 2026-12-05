# Tervyx 统一 API 命名与语义规范

本文档是 `ihb2032/tervyx` 跨容器、跨扫描器统一 API 词表的唯一权威定义。设计目标是：**语义相同的操作在库内保持同一动词与参数约定，消除同义重复方法，并清晰标注每个方法来自哪一语言生态的设计共识。**

## 1. 构造与转换约定

| 模式 | 规范签名 | 说明 |
| :--- | :--- | :--- |
| 规范构造器 | `Type::Type(...)` | 遵循 MoonBit 1.0 规范构造器，如 `@flat_map.FlatHashMap(entries, capacity~)`、`@btree.BTreeMap(entries)`、`@small_vec.SmallVec4(xs)`、`@small_vec.SmallBitSet(capacity~)`、`@slot_map.SlotMap(capacity~)`、`@memscan.SearchValues(needles)`、`@hash.RapidHasher(seed~)` |
| 兼容别名 | `#alias(from_array)` | 容器构造器接收 `ArrayView[...]` 时保留 `from_array` 别名，支持切片零拷贝入参 |
| 迭代器构建 | `from_iter(Iter[...]) -> Self` | 适用于无界集合/映射容器：`FlatHashMap`、`FlatHashSet`、`IntMap`、`SortedFlatMap`、`BTreeMap`、`BTreeSet`、`SmallVec4`、`SmallVec8` |
| 默认实例 | `impl Default` | 除必须显式指定固定容量上限的 `StaticVec` 与需给定字符集的 `SearchValues` 外，公开状态类型均实现 `Default` |
| 结构化调试 | `impl @debug.Debug` | 支持 `debug_inspect`，不额外维护冗余的 `Show` 格式化实现 |
| 相等性 | `impl Eq` | 具备值语义的容器与键类型实现 `Eq` |

### 所有权与零拷贝边界

- 公开 API 绝不直接持有调用方传入的可变容器引用（如 `Array`）；该约束由 `.github/scripts/check_array_copy_boundaries.py` 静态强制。
- 需要批量输出到调用方缓冲区时，统一采用 Go 风格追加写入参数 `dst : Array[...]`（见下节 `append_to` / `drain_into` / `range_into` / `find_all_byte_into`）。

## 2. 映射容器统一词表（Map）

适用类型：`@flat_map.FlatHashMap`、`@flat_map.IntMap`、`@flat_map.SortedFlatMap`、`@btree.BTreeMap`。

| 类别 | 方法名 | 统一语义 | 跨语言来源 |
| :--- | :--- | :--- | :--- |
| 查询规模 | `length()` / `is_empty()` | 返回元素数量与判空，`O(1)` | MoonBit / Rust |
| 存在性 | `contains(k) -> Bool` | 键存在返回 `true`（统一使用 `contains`，不使用 `contains_key`） | MoonBit `core` |
| 读取 | `get(k) -> V?` | 查找键对应值 | 通用 |
| 写入 / 替换 | `set(k, v) -> V?` | 插入或覆盖，返回旧值（无同义 `insert` 或 `insert_if_absent`） | MoonBit `core` |
| 惰性初始化 | `get_or_init(k, () -> V raise?) -> V raise?` | 键不存在时才调用闭包计算并插入，返回最终值 | MoonBit `core` / Rust `or_insert_with` |
| 原子状态转换 | `change(k, (V?) -> V? raise?) -> Unit raise?` | 单次查找完成“无→有 / 有→改 / 有→删 / 无→无”四态转换 | OCaml Jane Street `Core` |
| 原子更新 | `update(k, (V?) -> V raise?) -> Unit raise?` | 单次查找完成“缺失插入 / 存在覆盖” | OCaml Jane Street `Core` |
| 删除 | `remove(k) -> V?` | 删除键并返回旧值 | 通用 |
| 清空 | `clear()` | 移除现有元素，保留底层容量（如适用） | 通用 |
| 批量过滤 | `retain((K, V) -> Bool raise?)` | 仅保留谓词返回 `true` 的条目 | Rust `std` |
| 条件摘除 | `extract_if((K, V) -> Bool raise?, dst)` | 移除谓词返回 `true` 的条目并写入 `dst` | Rust `extract_if` + Go `dst` |
| 迭代 | `iter()` / `iter2()` / `keys()` / `values()` | 惰性迭代（带 `size_hint` 提示） | MoonBit `core` |
| 物化与导出 | `to_array()` / `append_to(dst)` | 分配新数组或零中间分配追加到 `dst` | MoonBit + Go `Append` |

### 有序映射扩展词表（Ordered Map）

适用类型：`@flat_map.SortedFlatMap`、`@btree.BTreeMap`。

| 方法名 | 语义 | 备注 |
| :--- | :--- | :--- |
| `min()` / `max()` | 返回最小 / 最大 `(K, V)?` | 两者共有 |
| `range(lo, hi) -> Iter2[K, V]` | 闭区间 `[lo, hi]` 惰性遍历 | 两者共有 |
| `range_into(lo, hi, dst)` | 闭区间 `[lo, hi]` 零中间分配追加到 `dst` | 两者共有 |
| `lower_bound(k)` / `upper_bound(k)` | 返回有序下标边界 | `SortedFlatMap` 专有（基于随机访问数组） |
| `pop_min()` / `pop_max()` | 弹出最小 / 最大条目 | `BTreeMap` 专有（树端 `O(log n)` 摘除） |

### 哈希映射容量控制扩展

适用类型：`@flat_map.FlatHashMap`、`@flat_map.IntMap`、`@flat_map.FlatHashSet`（前两者含 `shrink_to_fit`）。

- `capacity()`：返回当前桶表容量（2 的幂或 `0`）。
- `reserve(additional)`：确保至少还可容纳 `additional` 个新元素而不触发扩容。
- `shrink_to_fit()`：按当前有效元素数收缩桶表至最小合法 2 的幂容量。

## 3. 集合容器统一词表（Set）

适用类型：`@flat_map.FlatHashSet`、`@btree.BTreeSet`、`@small_vec.SmallBitSet`。

| 类别 | 方法名 | 统一语义 |
| :--- | :--- | :--- |
| 规模与判空 | `length()` / `is_empty()` | 返回基数（`SmallBitSet::length` 即置位计数）与判空 |
| 成员操作 | `contains(x)` / `insert(x) -> Bool` / `remove(x) -> Bool` / `clear()` | `insert`/`remove` 返回集合是否发生变化 |
| 迭代与导出 | `iter()` / `to_array()` / `append_to(dst)` | 统一迭代与缓冲区复用导出 |
| 过滤与摘除 | `retain(pred)` / `extract_if(pred, dst)` | 适用于 `FlatHashSet`、`BTreeSet` |
| 代数运算 | 通用集合：`union` / `intersection` / `difference` / `is_subset` / `is_disjoint`；位集合：`union_with` / `intersect_with` / `difference_with` | 通用集合返回新集合；`SmallBitSet` 提供零分配原地按字位运算 |
| 有序极值 | `min()`（`BTreeSet` 与 `SmallBitSet` 共有）；`max()` / `pop_min()` / `pop_max()` / `range()` / `range_into()`（`BTreeSet`） | `SmallBitSet` 另提供 `is_inline()`、`toggle(bit)`、`next_one(from)` |

## 4. 序列容器统一词表（Sequence）

适用类型：`@small_vec.SmallVec4`、`@small_vec.SmallVec8`、`@small_vec.StaticVec`。

| 类别 | 方法名 | 统一语义 |
| :--- | :--- | :--- |
| 规模与状态 | `length()` / `is_empty()` | 返回元素个数与判空 |
| 存储模式 | `is_inline()`（`SmallVec4`/`SmallVec8`/`SmallBitSet` 统一命名）；`capacity()` / `remaining_capacity()` / `is_full()`（`StaticVec`） | 弃用反义名 `is_spilled`，统一正向断言 `is_inline()` |
| 随机读写 | `get(i) -> T?` / `set(i, v) -> Bool` | 越界安全返回 `None` / `false`，不 panic |
| 增删 | `push(v)`（`SmallVec4`/`SmallVec8`）或 `try_push(v) -> Bool`（`StaticVec`）、`pop() -> T?`、`swap_remove(i) -> T?`、`clear()` | `SmallVec4`/`SmallVec8` 另支持 `insert` / `remove` / `truncate` / `shrink_to_inline` |
| 批量与流式 | `retain(pred)` / `each(f)` / `iter()` / `to_array()` / `append_to(dst)` / `drain_into(dst)` | `drain_into` 清空自身并按序写入 `dst` |

## 5. 代数竞技场统一词表（Generational Arena）

适用类型：`@slot_map.SlotMap`、`@slot_map.DenseSlotMap`、`@slot_map.SecondaryMap`，共享值类型句柄 `@slot_map.Key`。

| 类别 | 方法名 | 统一语义 |
| :--- | :--- | :--- |
| 分配新句柄 | `insert(v) -> Key`（`SlotMap`/`DenseSlotMap`）、`insert_with_key((Key) -> T) -> Key`（`SlotMap`） | 由主 arena 签发奇数活跃版本 `Key` |
| 按句柄写入 | `set(k, v)`（`SlotMap`/`DenseSlotMap` 返回 `Bool`；`SecondaryMap` 返回 `T?`） | 统一使用 `set` 表示“按已知 `Key` 写入”，区别于签发新键的 `insert` |
| 存在与读取 | `contains(k) -> Bool` / `get(k) -> T?` | 统一使用 `contains`（取代旧名 `contains_key`） |
| 原地转换 | `update(k, (T) -> T raise?) -> Bool raise?` | 单次版本校验与原地更新 |
| 删除与清空 | `remove(k) -> T?` / `clear()` | 删除后推进版本号，永久作废旧 `Key` |
| 批量与复用 | `retain` / `extract_if` / `append_to(dst)` / `drain_into(dst)` | 与 Map/Sequence 完全一致的零中间分配导出约定 |
| 迭代 | `iter()` / `iter2()` / `keys()` / `values()` | 三种 Arena 均完整实现 |

## 6. 字节扫描与哈希约定

- **`memscan`**：所有查找函数统一以 `find_` / `rfind_` 开头（`find_byte`、`rfind_byte`、`find_byte2`、`find_byte3`、`find_bytes`、`find_non_ascii`、`find_all_byte_into`），`SearchValues` 对应统一为 `contains`、`find_any`、`find_any_except`。
- **`hash`**：一次性求值函数以 `hash_` 开头（`hash_bytes`、`hash_string`、`hash_int`、`hash_int64`、`hash_uint64`），均接受可选 `seed~ : UInt64 = DEFAULT_SEED`；流式状态机 `RapidHasher` 提供 `write_byte` / `write_bytes` / `write_int` / `write_int64` / `write_uint64` / `write_string` 与 `finish()`。
