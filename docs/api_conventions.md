# Tervyx Unified API Conventions

This document is the authoritative specification for cross-package container,
scanner, filter, and hasher naming across `ihb2032/tervyx`. Operations with the
same semantics share the same verb, parameter order, and return convention
across packages, avoiding synonymous duplicates while preserving clear
cross-language ergonomics. Exhaustive per-type method signatures live in each
package's `pkg.generated.mbti` and `moon doc` HTML reference (not duplicated
here).

## 1. Construction, Conversion & Trait Conventions

| Pattern | Canonical Signature | Notes |
| :--- | :--- | :--- |
| Canonical constructor | `Type::Type(...)` | Follows MoonBit 1.0 canonical constructors: unbounded collections accept `(entries : ArrayView[...], capacity~)` (`FlatHashMap`, `FlatHashSet`, `IntMap`, `IntSet`, `SortedFlatMap`, `IndexMap`, `IndexSet`, `DaryHeap`, `IndexedHeap`, `StringInterner`, `BytesInterner`) or `(entries : ArrayView[...])` (`BTreeMap`, `BTreeSet`, `SmallVec4`, `SmallVec8`); fixed-capacity types take `(capacity : Int32)` (`StaticVec`, `RingBuf`, `ByteRing`, `LruCache`, `S3FifoCache`) |
| View alias | `#alias(from_array)` | Attached to canonical constructors accepting `ArrayView[...]` for zero-copy slice inputs |
| Iterator builder | `from_iter(Iter[...]) -> Self` | Provided by unbounded collections (`FlatHashMap`, `FlatHashSet`, `IntMap`, `IntSet`, `SortedFlatMap`, `IndexMap`, `IndexSet`, `DaryHeap`, `IndexedHeap`, `BTreeMap`, `BTreeSet`, `SmallVec4`, `SmallVec8`, `StringInterner`, `BytesInterner`) |
| Default instance | `impl Default` | Implemented by stateful public types except fixed-capacity types (`StaticVec`, `RingBuf`, `ByteRing`, `LruCache`, `S3FifoCache`, `TopK`), immutable filters (`SplitBlockBloom`, `BinaryFuse8`, `BinaryFuse16`), and `SearchValues` (require an explicit bound/pattern) |
| Structured debug | `impl @debug.Debug` | Supports `debug_inspect` snapshots without redundant `Show` formatters or extra `pub extend` methods |
| Equality | `impl Eq` | Implemented by value-semantic containers and handle types |

### Ownership & Zero-Allocation Output Boundaries

- Public functions do not retain caller-owned mutable containers (`Array`, etc.) without a visible copy; this rule is statically enforced by `.github/scripts/check_array_copy_boundaries.py`.
- Batch export methods follow Go's `Append`-into-destination pattern by accepting a caller-owned `dst : Array[...]` buffer (`append_to`, `drain_into`, `range_into`, `find_all_byte_into`).

## 2. Map Vocabulary

Applies uniformly to `@flat_map.FlatHashMap`, `@flat_map.IntMap`,
`@flat_map.SortedFlatMap`, `@index_map.IndexMap`, and `@btree.BTreeMap`
(bounded caches `@cache.LruCache` and `@cache.S3FifoCache` share the same
lookup, mutation, `change`, `each`, iteration, and export verbs):

| Category | Method | Unified Semantics | Cross-Language Inspiration |
| :--- | :--- | :--- | :--- |
| Size | `length()` / `is_empty()` | Entry count and emptiness check (`O(1)`) | MoonBit / Rust |
| Membership | `contains(k) -> Bool` | Presence check (`contains`, not `contains_key`) | MoonBit `core` |
| Lookup | `get(k) -> V?` | Value lookup | Standard |
| Insert / replace | `set(k, v) -> V?` | Inserts or overwrites and returns the previous value | MoonBit `core` |
| Lazy init | `get_or_init(k, () -> V raise?) -> V raise?` | Evaluates `init()` on miss, stores and returns the value | MoonBit `core` / Rust `or_insert_with` |
| Atomic state transition | `change(k, (V?) -> V? raise?) -> Unit raise?` | Single-lookup four-state transition (insert, update, delete, or no-op; replaces redundant `update`) | OCaml Jane Street `Core` |
| Deletion | `remove(k) -> V?` (`IndexMap`: explicit `swap_remove` / `shift_remove`) | Removes key and returns the previous value; `IndexMap` omits ambiguous `remove` (Rust `indexmap` 2.0) | Standard / Rust `indexmap` |
| Reset | `clear()` | Removes entries while keeping allocated capacity where applicable | Standard |
| Filter | `retain((K, V) -> Bool raise?)` | Retains entries where the predicate returns `true` | Rust `std` |
| Conditional extract | `extract_if((K, V) -> Bool raise?, dst)` | Removes matching entries and appends them to `dst` | Rust `extract_if` + Go `dst` |
| Visit & iterate | `each` / `iter()` / `iter2()` / `keys()` / `values()` | Zero-allocation `each` callback and lazy iterators with `size_hint` | MoonBit `core` |
| Export | `to_array()` / `append_to(dst)` / `drain_into(dst)` | Allocates fresh array, appends into `dst`, or moves into `dst` and clears | MoonBit + Go `Append` |

### Category Extensions

- **Ordered Maps (`SortedFlatMap`, `BTreeMap`)**: `min()`, `max()`, `range(lo, hi)`, `range_into(lo, hi, dst)`; `SortedFlatMap` adds `lower_bound` / `upper_bound`; `BTreeMap` adds `pop_min` / `pop_max`.
- **Hash Capacity Controls (`FlatHashMap`, `IntMap`, `IntSet`, `FlatHashSet`, `IndexMap`, `IndexSet`)**: `capacity()`, `reserve(additional)`, `shrink_to_fit()`.
- **Indexed Maps & Sets (`IndexMap`, `IndexSet`)**: `get_index`, `get_index_of`, `insert_full`, `first`, `last`, `pop`, explicit `swap_remove`/`swap_remove_index` (`O(1)`) vs `shift_remove`/`shift_remove_index` (`O(n)`), and `sort_keys`/`sort`/`sort_by`.

## 3. Set Vocabulary

Applies uniformly to `@flat_map.FlatHashSet`, `@flat_map.IntSet`,
`@index_map.IndexSet`, `@btree.BTreeSet`, and `@small_vec.SmallBitSet`:

| Category | Method | Unified Semantics |
| :--- | :--- | :--- |
| Cardinality | `length()` / `is_empty()` | Element count (`SmallBitSet::length` counts set bits) and emptiness check |
| Membership | `contains(x)` / `insert(x) -> Bool` / `remove(x) -> Bool` (`IndexSet`: `swap_remove` / `shift_remove`) / `clear()` | `insert` and removals return whether membership changed |
| Visit & export | `each` / `iter()` / `to_array()` / `append_to(dst)` / `drain_into(dst)` | Zero-allocation visit, lazy iteration, and caller-buffer export |
| Filtering | `retain(pred)` / `extract_if(pred, dst)` | Provided by general sets (`FlatHashSet`, `IntSet`, `IndexSet`, `BTreeSet`) |
| Set algebra | General sets: `union` / `intersection` / `difference` / `is_subset` / `is_disjoint`; bitset: `union_with` / `intersect_with` / `difference_with` | General sets return new sets; `SmallBitSet` mutates in place wordwise |

## 4. Sequence Vocabulary

Applies uniformly to `@small_vec.SmallVec4`, `@small_vec.SmallVec8`,
`@small_vec.StaticVec`, and `@ring.RingBuf`:

| Category | Method | Unified Semantics |
| :--- | :--- | :--- |
| Size & state | `length()` / `is_empty()` + `is_inline()` (`SmallVec*`) or `capacity()` / `remaining_capacity()` / `is_full()` (`StaticVec`, `RingBuf`) | Positive `is_inline()` predicate; explicit bounds on fixed-capacity sequences |
| Indexed access | `get(i) -> T?` / `set(i, v) -> Bool` | Bounds-checked without panicking |
| Mutation | `push` / `try_push*` / `push_overwrite*`, `pop*`, `swap_remove` (`SmallVec*`, `StaticVec`), `clear()` | `SmallVec*` also expose `insert`, `remove`, `truncate`, `shrink_to_inline` |
| Filtering & export | `retain(pred)` / `extract_if(pred, dst)` / `each(f)` / `iter()` / `to_array()` / `append_to(dst)` / `drain_into(dst)` | Exception-safe in-place compaction (`errdefer`) and caller-buffer reuse |

## 5. Generational Arena Vocabulary

Applies uniformly to `@slot_map.SlotMap`, `@slot_map.DenseSlotMap`, and
`@slot_map.SecondaryMap`, sharing `#valtype` handle `@slot_map.Key`:

| Category | Method | Unified Semantics |
| :--- | :--- | :--- |
| Handle allocation | `insert(v) -> Key` (`SlotMap`/`DenseSlotMap`), `insert_with_key((Key) -> T raise?) -> Key raise?` (`SlotMap`) | Mints live odd-version `Key` handles |
| Keyed write | `set(k, v)` (`SlotMap`/`DenseSlotMap` return `Bool`; `SecondaryMap` returns `T?`) | Writes by existing `Key` (`SecondaryMap::set` rejects stale keys) |
| Presence & lookup | `contains(k) -> Bool` / `get(k) -> T?` | Unified `contains` verb |
| In-place transform | `update(k, (T) -> T raise?) -> Bool raise?` | Version-checked in-place transformation (arenas mint keys via `insert` rather than `change`) |
| Removal | `remove(k) -> T?` / `clear()` | Advances slot version to permanently invalidate stale handles |
| Filter, visit & export | `retain` / `extract_if` / `each` / `iter()` / `iter2()` / `keys()` / `values()` / `to_array()` / `append_to(dst)` / `drain_into(dst)` | Full parity across the 3 arena types |

## 6. Specialized Package Naming Rules

For exhaustive per-type signatures, see `pkg.generated.mbti` or the generated
`moon doc` API reference:

- **`filter`**: Uniform key dispatch via `pub(open) trait FilterKey` (`insert`, `contains`, `from_keys`) with `*_hash(UInt64)` / `from_hashes` escape hatches for precomputed 64-bit hashes and Parquet/wire `to_bytes` / `from_bytes`.
- **`heap`**: `DaryHeap` & `IndexedHeap` follow canonical `#alias(from_array)` constructors plus `drain_sorted_into`; `TopK` uses `TopK::largest(k, values~)` / `TopK::smallest(k, values~)` + `offer` / `offer_all` / `offer_iter` / `merge`.
- **`cache`**: Fixed-capacity caches share Map verbs plus `peek`, `set_evicting`, and `#valtype CacheStats` (`stats` / `reset_stats`); `TinyLfuSketch` exposes `increment` / `estimate` plus `increment_hash32` / `estimate_hash32`.
- **`intern`**: `#valtype Symbol` (`null`, `is_null`, `index`); `StringInterner` & `BytesInterner` use canonical `#alias(from_array)` constructors, borrowed-view `intern`, owned `intern_string` / `intern_bytes`, and `O(1)` `resolve`.
- **`memscan` & `hash`**: Scanners use `find_` / `rfind_` prefixes (`find_all_byte_into` for caller-buffer reuse); one-shot hashers use `hash_` with optional `seed~`, and streaming `RapidHasher` uses `write_` + `finish`.
