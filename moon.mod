name = "ihb2032/tervyx"

version = "0.1.0"

supported_targets = [ "wasm", "wasm-gc", "js", "native" ]

warnings = "+a-unnecessary_annotation-test_unqualified_package-unqualified_local_using-missing_invariant-missing_reasoning-alert_visibility"

readme = "README.md"

repository = "https://github.com/ihb2032/tervyx"

license = "Apache-2.0"

keywords = [
  "collections",
  "data-structures",
  "hash",
  "simd",
  "btree",
  "swisstable",
  "slotmap",
  "smallvec",
]

description = "Zero-dependency, cross-backend high-performance core extension library for MoonBit (XXH64, SIMD memscan, SmallVec/SmallBitSet, SlotMap, SwissTable/IntMap, BTreeMap)"
