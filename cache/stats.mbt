///|
const STAT_CARRY : Int32 = 1073741824

///|
#inline
fn combine_stat(lo : Int32, hi : Int32) -> Int64 {
  (hi.to_int64() << 30) | lo.to_int64()
}

///|
/// Lightweight value-type snapshot of cache access counters (`hits`, `misses`,
/// and `evictions`).
#valtype
#derive(Eq, @debug.Debug)
pub struct CacheStats {
  priv hits : Int64
  priv misses : Int64
  priv evictions : Int64
}

///|
/// Returns the total number of cache hits recorded.
#inline
pub fn CacheStats::hits(self : CacheStats) -> Int64 {
  self.hits
}

///|
/// Returns the total number of cache misses recorded.
#inline
pub fn CacheStats::misses(self : CacheStats) -> Int64 {
  self.misses
}

///|
/// Returns the total number of entries evicted due to capacity limits.
#inline
pub fn CacheStats::evictions(self : CacheStats) -> Int64 {
  self.evictions
}

///|
/// Returns the hit ratio `hits / (hits + misses)` in `[0.0, 1.0]`, or `0.0`
/// when no lookups have been recorded.
pub fn CacheStats::hit_rate(self : CacheStats) -> Double {
  let lookups = self.hits + self.misses
  if lookups <= 0L {
    0.0
  } else {
    self.hits.to_double() / lookups.to_double()
  }
}

///|
pub impl Default for CacheStats with fn default() {
  { hits: 0L, misses: 0L, evictions: 0L, }
}
