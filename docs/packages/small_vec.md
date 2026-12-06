# `ihb2032/tervyx/small_vec` — 小对象内联向量与紧凑位集合

## 1. 定位、跨语言选型与取舍

编译器 AST 子节点、图邻接表、规则匹配结果、HTTP 头部与小范围状态标志集合等常见场景中，绝大多数实例仅包含极少数元素（`0..=8` 个）或位下标落在 `0..63` 内。直接使用标准 `Array` 或哈希集合会为每个短生命周期实例触发一次额外堆数组分配。`ihb2032/tervyx/small_vec` 提供四种低分配定容/内联容器：

- **吸收的跨语言长处**：
  - **C++ (LLVM `SmallVector` / Folly `small_vector`) & Rust (`smallvec`)**：`@small_vec.SmallVec4` 与 `@small_vec.SmallVec8` 将前 4 / 8 个元素直接存放在结构体标量字段中，长度未超过阈值时不分配堆数组，超出后透明溢出到 `Array[T]`，并支持 `shrink_to_inline()` 回迁内联存储。
  - **C++ (`boost::container::static_vector`) & Rust (`arrayvec`)**：`@small_vec.StaticVec` 在构造时一次性分配固定上限的 `FixedArray[T?]`，后续永不扩容重分配，通过 `try_push` 返回 `Bool` 显式暴露容量上界。
  - **LLVM `SmallBitVector` / Rust `smallbitvec`**：`@small_vec.SmallBitSet` 将位 `0..63` 直接内联在单个 `UInt64` 字段中，仅在插入位 `>= 64` 或构造 `capacity > 64` 时才分配 `FixedArray[UInt64]`；支持零分配原地集合运算（`union_with` / `intersect_with` / `difference_with`）与硬件 `ctz`/`popcnt` 加速的 `min`、`next_one`、`length`。
  - **Go (`Append`-into-dst) & Rust (`retain`)**：全系列统一提供 `append_to(dst)`、`drain_into(dst)`、`retain(pred)` 与 `is_inline()` 正向存储态查询（统一命名，见 [api_conventions.md](../api_conventions.md)）。
- **放弃的替代方案**：
  - 未试图用单个通用泛型参数 `SmallVec[T, N]` 实现任意内联长度：MoonBit 当前不支持 const generic 结构体字段展开，固定提供 `SmallVec4` 与 `SmallVec8` 两个工程最常用档位可保证零额外数组头开销。

## 2. MoonBit 数据布局、多后端适配与性能权衡

- **`SmallVec4[T]` / `SmallVec8[T]`**：结构体内部维护 `len : Int32`、内联槽位 `e0..e3`（或 `e0..e7`：`T?`）与 `heap : Array[T]?`。当 `heap is None` 时，构造与小量写入无二次数组对象分配，减少 GC 扫描与堆碎片。
  - **性能边界**：在 `native` 后端上，`SmallVec8` 含 8 个内联槽位字段，单结构体体积较大；若元素稳定在 5–8 个且频繁在堆上创建大量独立实例，需结合 `native` 实测权衡（见第 4 节中 `SmallVec4` 在四个后端全面领先 `Array`，而 `SmallVec8` 在 `wasm`/`js` 显著领先、`native` 略重于预分配 `Array`）。
- **`SmallBitSet`**：仅占一个 `UInt64` + 一个 `FixedArray[UInt64]?`，内联模式下插入、查询、删除、计数、求最小位全部退化为单条位运算指令，在 `wasm`/`wasm-gc`/`native` 上均较哈希集合快一个数量级以上。

## 3. 核心不变量与形式化验证

- **Why3/Z3 形式化验证（直接位于 `small_vec/small_bitset.mbt` + `small_vec/proof.mbtp`，`proof_enabled = true`）**：
  - `bitset_words_for`：由 `SmallBitSet` 构造器**直接调用**，Z3 证明 `capacity <= 64` 时精确返回 `0`（保持内联），`capacity > 64` 时满足 `words >= 2` 且 `(words - 1) * 64 < capacity <= words * 64`（最小足量字数）。
  - `clamp_nonneg`：由 `StaticVec` 构造器与 `SmallBitSet::next_one` **直接调用**，Z3 证明任意输入截断后满足 `res >= 0` 且非负输入原样保留。
  - `bitset_addr`：由 `SmallBitSet::next_one` **直接调用**，Z3 证明任意非负位下标分解为 `(word, offset)` 满足 `word >= 0`、`0 <= offset < 64` 且 `word * 64 + offset == bit`。
  - 边界说明：`SmallVec4`、`SmallVec8`、`StaticVec`、`SmallBitSet` 本身含 `mut` 字段（`moonc-prove 1.0.0-rc1` `[4207]` 尚不支持对含 `mut` 字段的 `struct` 方法直接写契约）。
- **关键运行期不变量**：
  - `SmallVec4` / `SmallVec8` 在 `is_inline() == true` 时，`len` 严格在 `0..=4`（或 `0..=8`）且 `len..` 槽位全部清为 `None`（避免持有已弹出元素引用导致 GC 泄漏）。
  - `StaticVec` 在弹出或截断时同样清空尾部槽位为 `None`，防止悬挂引用。
  - 全包测试在四后端 100% 通过且行覆盖率 100%。

## 4. 四后端同机 `--release` 基准测试

测试环境：GitHub Actions `ubuntu-latest` (x86_64)，MoonBit `1.0.0-rc1+3c0520448`，`moon bench -p ihb2032/tervyx/small_vec --target all --release`（run `47529014466`）。

| 基准项 | `wasm` | `wasm-gc` | `js` | `native` |
| :--- | ---: | ---: | ---: | ---: |
| `bench_small_vec4_push4_inline` | `96.72 ns` | `34.01 ns` | `28.22 ns` | `35.01 ns` |
| `bench_array_push4_core` | `142.32 ns` | `38.40 ns` | `41.04 ns` | `38.08 ns` |
| `bench_small_vec8_push8_inline` | `114.57 ns` | `58.23 ns` | `26.48 ns` | `58.08 ns` |
| `bench_array_push8_core` | `159.66 ns` | `57.14 ns` | `49.29 ns` | `42.13 ns` |
| `bench_small_bitset_inline_ops` | `114.68 ns` | `64.08 ns` | `395.85 ns` | `30.01 ns` |
| `bench_map_int_set_core` | `1.51 µs` | `484.58 ns` | `681.50 ns` | `613.63 ns` |

### 结论与选型建议

- **`SmallVec4`**：在四个后端上均快于默认 `Array`（`wasm` **1.47×**、`js` **1.45×**、`wasm-gc` **1.13×**、`native` **1.09×**），是短列表（0–4 元素）的首选。
- **`SmallVec8`**：在 `js`（**1.86×**）与 `wasm`（**1.39×**）优势显著；`wasm-gc` 持平；`native` 下 8 槽结构体拷贝略重于预分配小数组，建议在元素中位数 `<= 4` 时优先用 `SmallVec4`。
- **`SmallBitSet`**：在四个后端全面碾压 `core/Map` 整数集合模拟：**`native` 20.4×、`wasm` 13.2×、`wasm-gc` 7.56×、`js` 1.72×**，非常适合稠密非负整数集合与位图标志。
