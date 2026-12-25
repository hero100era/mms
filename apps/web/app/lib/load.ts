import { AsyncLocalStorage } from 'node:async_hooks'
import { logError } from '../logger.ts'
import type { AnyRequestContext } from '../actions/context.ts'
import { getRequestId } from '../actions/context.ts'

const requestDegradedMap = new WeakMap<object, Set<string>>()
const degradedBannerStorage = new AsyncLocalStorage<string | undefined>()

function recordRequestDegraded(context: AnyRequestContext, label: string): void {
  if (!context || typeof context !== 'object') return
  let set = requestDegradedMap.get(context as object)
  if (!set) {
    set = new Set<string>()
    requestDegradedMap.set(context as object, set)
  }
  set.add(label)
}

export function getRequestDegradedBanner(context: AnyRequestContext): string | undefined {
  if (!context || typeof context !== 'object') return undefined
  let set = requestDegradedMap.get(context as object)
  if (!set || set.size === 0) return undefined
  return formatDegradedLabels([...set])
}

export function runWithDegradedBanner<T>(banner: string | undefined, fn: () => T): T {
  return degradedBannerStorage.run(banner, fn)
}

export function getCurrentDegradedBanner(): string | undefined {
  return degradedBannerStorage.getStore()
}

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
    recordRequestDegraded(context, label)
    return { data: fallback, degraded: true, label }
  }
}

export function formatDegradedBanner(
  results: ReadonlyArray<SoftLoadResult<unknown>>,
): string | undefined {
  let failed = results.filter((r) => r.degraded && r.label).map((r) => r.label!)
  if (failed.length === 0) return undefined
  return `Some data could not be loaded (${failed.join(', ')}). Displayed results may be incomplete.`
}

type LoaderMap = Record<string, () => Promise<unknown>>

export async function loadPage<
  R extends LoaderMap,
  O extends LoaderMap = Record<string, never>,
>(
  context: AnyRequestContext,
  required: R,
  optional: O = {} as O,
  fallbacks: { [K in keyof O]: Awaited<ReturnType<O[K]>> } = {} as {
    [K in keyof O]: Awaited<ReturnType<O[K]>>
  },
): Promise<{
  data: { [K in keyof R]: Awaited<ReturnType<R[K]>> } & {
    [K in keyof O]: Awaited<ReturnType<O[K]>>
  }
  degradedBanner?: string
}> {
  let reqKeys = Object.keys(required) as Array<keyof R>
  let optKeys = Object.keys(optional) as Array<keyof O>

  let reqPromises = reqKeys.map((k) => required[k]!())
  let optPromises = optKeys.map((k) =>
    softLoad(context, String(k), optional[k]!, fallbacks[k]),
  )

  let [reqResults, optResults] = await Promise.all([
    Promise.all(reqPromises),
    Promise.all(optPromises),
  ])

  let data = {} as Record<string, unknown>
  reqKeys.forEach((k, i) => {
    data[String(k)] = reqResults[i]
  })
  optKeys.forEach((k, i) => {
    data[String(k)] = optResults[i]!.data
  })

  let degradedBanner = formatDegradedBanner(optResults)
  return {
    data: data as { [K in keyof R]: Awaited<ReturnType<R[K]>> } & {
      [K in keyof O]: Awaited<ReturnType<O[K]>>
    },
    ...(degradedBanner ? { degradedBanner } : {}),
  }
}

export async function softLoadValue<T>(
  context: AnyRequestContext,
  label: string,
  loader: () => Promise<T>,
  fallback: T,
  degradedLabels: string[],
): Promise<T> {
  let result = await softLoad(context, label, loader, fallback)
  if (result.degraded) {
    degradedLabels.push(label)
  }
  return result.data
}

export function formatDegradedLabels(labels: readonly string[]): string | undefined {
  if (labels.length === 0) return undefined
  return `Some data could not be loaded (${labels.join(', ')}). Displayed results may be incomplete.`
}
