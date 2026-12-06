// Short-TTL in-process cache for immutable / rarely-changing reference catalogs
// (certificate types, vessel types, classification societies, status enums).
// Prevents repeated PostgREST HTTP fan-out on every page render (PERF-04).

const DEFAULT_CATALOG_TTL_MS = 5 * 60 * 1000

interface CatalogEntry<T> {
  value: T
  expiresAt: number
}

const catalogCache = new Map<string, CatalogEntry<unknown>>()

export async function getCachedCatalog<T>(
  key: string,
  loader: () => Promise<T>,
  ttlMs = DEFAULT_CATALOG_TTL_MS,
): Promise<T> {
  let now = Date.now()
  let hit = catalogCache.get(key) as CatalogEntry<T> | undefined
  if (hit && hit.expiresAt > now) {
    return hit.value
  }
  let value = await loader()
  catalogCache.set(key, { value, expiresAt: now + ttlMs })
  return value
}

export function clearCatalogCache(key?: string): void {
  if (key === undefined) {
    catalogCache.clear()
  } else {
    catalogCache.delete(key)
  }
}
