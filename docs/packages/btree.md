# `ihb2032/tervyx/btree` — 高扇出缓存友好 B-Tree 映射与集合

## 1. 定位、跨语言选型与取舍

平衡二叉搜索树（如红黑树、AVL 树、Treap）每个节点仅存放 1 个键，插入 1000 个元素就需要分配 1000 个独立堆节点并维护大量父子指针，缓存局部性与分配开销较高。`ihb2032/tervyx/btree` 实现高扇出多路 B-Tree（`@btree.BTreeMap` 与 `@btree.BTreeSet`），吸收主流系统库的设计经验并补齐现代函数式/零分配接口：

- **吸收的跨语言长处**：
  - **C++ (Abseil `btree_map`) & Rust (`std::collections::BTreeMap`)**：采用最小度 `B = 8`（`MIN_KEYS = 7`，`MAX_KEYS = 15`，内部节点最多 16 个子指针），单个节点的键数组连续存放，树高压缩至 $\lceil \log_8 n \rceil$（100 万键高度 `<= 7`），批量插入时的节点分配次数减少约 10 倍，且顺序插入不触发旋转抖动。
  - **OCaml (Jane Street `Core`)**：`@btree.BTreeMap::change` 通过内部单趟递归 `Node::change_rec` 在**单次树遍历**内完成“查询 + 决定插入/原地修改/删除 + 分裂或借键合并再平衡”，避免先 `get` 再 `set`/`remove` 的二次寻路。
  - **Rust (`extract_if`, `retain`, `pop_min`, `pop_max`) & Go (`append_to`, `range_into`)**：支持闭区间惰性迭代 `range(lo, hi)`、零中间分配区间收集 `range_into(lo, hi, dst)`、树端 `O(log n)` 极值弹出 `pop_min` / `pop_max` 以及条件摘除 `extract_if`。
- **放弃的替代方案**：
  - 未采用 B+Tree（仅叶节点存值、内部节点存副本键 + 叶链表）：B+Tree 在 `BTreeMap` 需要额外复制键对象并在删除时维护双向叶链表，代码与写放大复杂度更高；本实现参考 Rust `BTreeMap` 与 Abseil 在所有节点直接存 `(K, V)`，兼顾内存紧凑与无键拷贝。

## 2. MoonBit 数据布局、多后端适配与性能权衡

- **节点布局**：每个 `Node[K, V]` 持有三个连续数组 `keys : Array[K]`、`vals : Array[V]`、`children : Array[Node[K, V]]`（叶节点的 `children` 为空）。构造叶节点预分配 15 槽、内部节点额外预分配 16 个子槽，节点分裂后半满（7 / 8 键），在顺序与随机插入下大幅减少对象分配次数。
- **节点内二分查找**：`Node::search` 对 `keys` 使用功能式 `for lo, hi ... nobreak` 二分，最多 4 次比较定位目标键或子树路由槽。
- **后端实情（重要取舍）**：
  - **顺序/批量插入**：`BTreeMap` 在**全部四个后端**均大幅快于 `core/sorted_map`（**1.40×–2.26×**），因为节点分配数降低了一个数量级且无红黑树逐次旋转。
  - **1000 键随机点查与全表遍历**：在当前 `n = 1000` 规模下，MoonBit 泛型的 `Array[K]` 二分比较（含数组边界检查与泛型 `Compare` 派发）以及迭代器闭包栈帧，使点查与全表迭代略慢于 `core/sorted_map` 的指针直跳二叉树；但随着规模增大或范围查询（`range` / `range_into`）占主导，B-Tree 的低树高与节点内连续扫描优势会更明显（例如 `bench_btree_range_200_of_1000` 在 `wasm-gc` 仅 `3.55 µs`、`native` 仅 `6.67 µs`）。

## 3. 核心不变量、差分测试与形式化验证

B-Tree 维护四条结构不变量：
- **INV1（严格有序）**：每个节点内 `keys[0] < keys[1] < ... < keys[k-1]`。
- **INV2（节点填充度）**：非根节点满足 `7 <= keys.length() <= 15`；非空根节点满足 `1 <= keys.length() <= 15`。
- **INV3（子树键界）**：内部节点 `children.length() == keys.length() + 1`，且第 `i` 棵子树的所有键严格位于 `(keys[i-1], keys[i])` 之间。
- **INV4（等深叶节点）**：所有叶节点深度完全相同且等于 `height`。

- **Why3/Z3 形式化验证（`internal/verified_core`）**：
  - `@verified_core.btree_split_counts`：由 `Node::split_overfull` **直接调用**，Z3 证明过满节点（`MAX_KEYS + 1 == 16` 键）围绕中位 `MIN_KEYS == 7` 分裂后，左右兄弟分别保留 `7` 和 `8` 键，严格满足 INV2（`MIN_KEYS <= count <= MAX_KEYS`）且键总数守恒（`left + 1 + right == MAX_KEYS + 1`）。
  - `@verified_core.btree_merge_count`：Z3 证明欠满子节点（`MIN_KEYS - 1` 键）+ 父分隔键（`1`）+ 最小兄弟（`MIN_KEYS` 键）合并后的总键数严格落在 `[MIN_KEYS, MAX_KEYS]` 内，永不触发合并溢出。
  - `@verified_core.btree_search_prefix`：Z3 对泛型 `[T : Compare]` 证明严格有序前缀上的二分查找：命中时必有 `xs[idx] == key`，未命中时 `idx` 是满足 INV3 的唯一路由槽（`xs[0..<idx] < key < xs[idx..<len]`）。
- **白盒不变量校验与差分测试**：`btree/btree_wbtest.mbt` 在每次插入、删除、`pop_min`/`pop_max` 与 `change` 序列后递归检查全部四条不变量 INV1–INV4，并与参考有序映射做多千步随机差分测试；全包行覆盖率 100%。

## 4. 四后端同机 `--release` 基准测试

测试环境：GitHub Actions `ubuntu-latest` (x86_64)，MoonBit `1.0.0-rc1+3c0520448`，`moon bench -p ihb2032/tervyx/btree --target all --release`（run `47529014466`）。

| 基准项 | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_btree_insert_seq_1000` | `313.95 µs` | `67.35 µs` | `83.61 µs` | `97.35 µs` |
| `bench_core_sorted_map_insert_seq_1000` | `709.97 µs` | `94.47 µs` | `124.32 µs` | `168.77 µs` |
| `bench_btree_lookup_1000` | `219.41 µs` | `32.52 µs` | `64.54 µs` | `66.85 µs` |
| `bench_core_sorted_map_lookup_1000` | `103.02 µs` | `10.14 µs` | `51.80 µs` | `29.29 µs` |
| `bench_btree_iter_1000` | `82.25 µs` | `15.56 µs` | `17.48 µs` | `33.48 µs` |
| `bench_core_sorted_map_iter_1000` | `63.19 µs` | `11.71 µs` | `12.06 µs` | `20.95 µs` |
| `bench_btree_range_200_of_1000` | `16.79 µs` | `3.55 µs` | `3.98 µs` | `6.67 µs` |

### 结论与选型建议

- **写密集 / 顺序构建**：`BTreeMap` 在**全部四个后端**均明显快于 `core/sorted_map`：**`wasm` 2.26×、`native` 1.73×、`js` 1.49×、`wasm-gc` 1.40×**，且堆对象分配数量降低约一个数量级。
- **范围查询与单趟修改**：需要闭区间 `range`/`range_into`、双端极值弹出 `pop_min`/`pop_max` 或单趟原子 `change`/`update` 时，优先选用 `BTreeMap` / `BTreeSet`。
- **中小规模只读有序点查（约 `<= 256` 键）**：优先选用 [`SortedFlatMap`](flat_map.md)；极热点单点查找且不依赖顺序插入吞吐的 `wasm-gc` 场景可评估 `core/sorted_map`。
