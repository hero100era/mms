// E-2: Helper for optional/secondary loader fetches that replaces silent `.catch(() => [])`.
// Logs the underlying failure with correlation metadata and returns a degraded flag so
// the page can render a visible warning banner instead of misleadingly showing an empty state.

import { logError } from '../logger.ts'
import type { AnyRequestContext } from './context.ts'
import { getRequestId } from './context.ts'

export interface SoftLoadResult<T> {
  data: T
  degraded: boolean
  label?: string
}

export async function softLoad<T>(
  context: AnyRequestContext,
  label: string,
  loader: () => Promise<T>,
  fallback: T,
): Promise<SoftLoadResult<T>> {
  try {
    let data = await loader()
    return { data, degraded: false }
  } catch (err) {
    logError('soft_load_degraded', err, {
      label,
      requestId: getRequestId(context) ?? 'none',
    })
    return { data: fallback, degraded: true, label }
  }
}

export function formatDegradedBanner(results: ReadonlyArray<SoftLoadResult<unknown>>): string | undefined {
  let failed = results.filter((r) => r.degraded && r.label).map((r) => r.label!)
  if (failed.length === 0) return undefined
  return `Some data could not be loaded (${failed.join(', ')}). Displayed results may be incomplete.`
}
