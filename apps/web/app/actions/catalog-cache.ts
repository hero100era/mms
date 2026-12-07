// Short-TTL in-process cache for immutable / rarely-changing global reference
// catalogs (certificate types, vessel types, classification societies, status enums).
// Prevents repeated PostgREST HTTP fan-out on every page render (PERF-04 / R-04).
//
// Scope policy: ONLY global, non-RLS-scoped reference tables may be cached here.
// Caller-specific or tenant-scoped datasets (e.g. organizations, org_units, ships)
// must bypass this cache.

const DEFAULT_CATALOG_TTL_MS = 5 * 60 * 1000
export const MAX_CATALOG_ENTRIES = 100

interface CatalogEntry<T> {
  value: T
  expiresAt: number
}

const catalogCache = new Map<string, CatalogEntry<unknown>>()
const inflightLoads = new Map<string, Promise<unknown>>()
const keyGenerations = new Map<string, number>()
let globalGeneration = 0

function currentGeneration(key: string): number {
  return globalGeneration + (keyGenerations.get(key) ?? 0)
}

function setBoundedEntry(key: string, entry: CatalogEntry<unknown>, maxEntries: number): void {
  if (catalogCache.has(key)) {
    catalogCache.delete(key)
  } else {
    while (catalogCache.size >= maxEntries) {
      let oldest = catalogCache.keys().next()
      if (oldest.done) break
      catalogCache.delete(oldest.value)
    }
  }
  catalogCache.set(key, entry)
}

export async function getCachedCatalog<T>(
  key: string,
  loader: () => Promise<T>,
  ttlMs = DEFAULT_CATALOG_TTL_MS,
  maxEntries = MAX_CATALOG_ENTRIES,
): Promise<T> {
  let now = Date.now()
  let hit = catalogCache.get(key) as CatalogEntry<T> | undefined
  if (hit && hit.expiresAt > now) {
    // Refresh LRU position on cache hit.
    catalogCache.delete(key)
    catalogCache.set(key, hit)
    return hit.value
  }
  if (hit) {
    catalogCache.delete(key)
  }

  let existing = inflightLoads.get(key) as Promise<T> | undefined
  if (existing) {
    return existing
  }

  let startGen = currentGeneration(key)
  let loadPromise = Promise.resolve()
    .then(() => loader())
    .then((value) => {
      // Only populate the cache if the key was not invalidated while in flight
      // and a positive TTL was requested.
      if (ttlMs > 0 && currentGeneration(key) === startGen) {
        setBoundedEntry(key, { value, expiresAt: Date.now() + ttlMs }, maxEntries)
      }
      return value
    })
    .finally(() => {
      if (inflightLoads.get(key) === loadPromise) {
        inflightLoads.delete(key)
      }
    })

  inflightLoads.set(key, loadPromise)
  return loadPromise
}

export function clearCatalogCache(key?: string): void {
  if (key === undefined) {
    globalGeneration++
    catalogCache.clear()
    inflightLoads.clear()
    keyGenerations.clear()
  } else {
    keyGenerations.set(key, (keyGenerations.get(key) ?? 0) + 1)
    catalogCache.delete(key)
    inflightLoads.delete(key)
  }
}
