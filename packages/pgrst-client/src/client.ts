import {
  ForbiddenError,
  PgrstError,
  type PgrstErrorBody,
  UnauthorizedError,
} from './errors.ts'
import type { ApiViews } from './types/views.ts'
import type { ApiRpcs } from './types/rpcs.ts'

export type PgrstClientOptions = {
  baseUrl: string
  token?: string
  requestId?: string
  traceparent?: string
  clientIp?: string
  fetch?: typeof fetch
  timeoutMs?: number
}

export type PgrstSelectParams =
  | Record<string, string | readonly string[]>
  | ReadonlyArray<readonly [string, string]>

export type PgrstRequestOptions = {
  method?: string
  body?: unknown
  headers?: Record<string, string>
  idempotencyKey?: string
  signal?: AbortSignal
}

export type PgrstPageOptions = {
  /** Column to keyset-paginate on (defaults to 'id'). */
  cursorColumn?: string
  /** Sort direction on the cursor column (defaults to 'desc'). */
  direction?: 'asc' | 'desc'
  /** Opaque cursor value returned as `nextCursor` from the previous page. */
  cursor?: string | null
  /** Maximum number of rows per page (defaults to 50, clamped to 1..500). */
  pageSize?: number
}

export type PgrstPageResult<T> = {
  items: T[]
  nextCursor: string | null
  hasMore: boolean
}

export type PgrstCountedResult<T> = {
  items: T[]
  total: number
}

/**
 * Extracts the exact row total from a PostgREST `Content-Range` response header
 * (e.g. `0-19/142`, `*\/0`, `*\/142`), returning `fallback` when the header is
 * missing or uses a wildcard total (`0-19/*`).
 */
export function parseContentRangeTotal(header: string | null, fallback: number): number {
  if (!header) return fallback
  let match = /\/(\d+)$/.exec(header.trim())
  if (!match) return fallback
  let parsed = Number.parseInt(match[1], 10)
  return Number.isFinite(parsed) && parsed >= 0 ? parsed : fallback
}

export class PgrstClient {
  readonly baseUrl: string
  readonly token: string | undefined
  readonly requestId: string | undefined
  readonly traceparent: string | undefined
  readonly clientIp: string | undefined
  readonly fetch: typeof fetch
  readonly timeoutMs: number

  constructor(options: PgrstClientOptions) {
    if (options.token !== undefined && /[\r\n\x00-\x1f\x7f\s]/.test(options.token)) {
      throw new Error('PgrstClient token must not contain whitespace or control characters')
    }
    this.baseUrl = options.baseUrl.replace(/\/+$/, '')
    this.token = options.token
    this.requestId = options.requestId
    this.traceparent = options.traceparent
    this.clientIp = options.clientIp
    this.fetch = options.fetch ?? fetch
    this.timeoutMs = options.timeoutMs ?? 15_000
  }

  private headers(extra?: Record<string, string>): Record<string, string> {
    let headers: Record<string, string> = {}
    if (extra) {
      for (let [k, v] of Object.entries(extra)) {
        let lower = k.toLowerCase()
        if (
          lower === 'authorization' ||
          lower === 'x-request-id' ||
          lower === 'traceparent' ||
          lower === 'x-client-ip' ||
          lower === 'accept-profile' ||
          lower === 'content-profile' ||
          lower === 'prefer'
        ) {
          continue
        }
        headers[k] = v
      }
    }
    if (this.token) headers['Authorization'] = `Bearer ${this.token}`
    if (this.requestId) headers['X-Request-Id'] = this.requestId
    if (this.traceparent) headers['traceparent'] = this.traceparent
    if (this.clientIp) headers['X-Client-Ip'] = this.clientIp
    return headers
  }

  private buildSelectPath(view: string, params?: PgrstSelectParams): string {
    if (!/^[a-zA-Z_][a-zA-Z0-9_]*$/.test(view)) {
      throw new Error(`Invalid PostgREST view identifier: ${view}`)
    }
    let qs = ''
    if (params) {
      let sp = new URLSearchParams()
      if (Array.isArray(params)) {
        for (let [k, v] of params) {
          sp.append(k, v)
        }
      } else {
        for (let [k, v] of Object.entries(params)) {
          if (typeof v === 'string') {
            sp.append(k, v)
          } else {
            for (let item of v) sp.append(k, item)
          }
        }
      }
      let encoded = sp.toString()
      if (encoded) qs = `?${encoded}`
    }
    return `/${view}${qs}`
  }

  private async fetchRaw(
    path: string,
    options: PgrstRequestOptions = {},
    trustedHeaders?: Record<string, string>,
  ): Promise<Response> {
    if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(path) || path.startsWith('//')) {
      throw new Error(`PgrstClient.request rejects absolute URLs: ${path}`)
    }
    let url = `${this.baseUrl}${path.startsWith('/') ? '' : '/'}${path}`
    let baseParsed = new URL(this.baseUrl)
    let resolved = new URL(url)
    let basePath = baseParsed.pathname.replace(/\/+$/, '')
    if (
      resolved.origin !== baseParsed.origin ||
      (basePath !== '' &&
        resolved.pathname !== basePath &&
        !resolved.pathname.startsWith(`${basePath}/`))
    ) {
      throw new Error(`PgrstClient.request rejects URL outside baseUrl: ${path}`)
    }
    let headers = this.headers(options.headers)
    if (trustedHeaders) {
      for (let [k, v] of Object.entries(trustedHeaders)) {
        headers[k] = v
      }
    }

    if (options.idempotencyKey) {
      headers['Idempotency-Key'] = options.idempotencyKey
    }

    let timeoutSignal = AbortSignal.timeout(this.timeoutMs)
    let init: RequestInit = {
      method: options.method ?? (options.body !== undefined ? 'POST' : 'GET'),
      headers,
      signal: options.signal ? AbortSignal.any([options.signal, timeoutSignal]) : timeoutSignal,
    }

    if (options.body !== undefined) {
      headers['Content-Type'] = 'application/json'
      init.body = JSON.stringify(options.body)
    }

    return this.fetch(url, init)
  }

  private async throwForErrorResponse(res: Response): Promise<never> {
    let body: PgrstErrorBody = {}
    try {
      let text = await res.text()
      try {
        body = JSON.parse(text) as PgrstErrorBody
      } catch {
        body = { message: text || res.statusText }
      }
    } catch {
      body = { message: res.statusText }
    }
    if (res.status === 401) throw new UnauthorizedError(body)
    if (res.status === 403) throw new ForbiddenError(body)
    throw new PgrstError(res.status, body)
  }

  private async parseJsonResponse<T>(res: Response): Promise<T> {
    if (res.status === 204) return undefined as T
    let text = await res.text()
    if (!text || text.trim() === '') return undefined as T
    try {
      return JSON.parse(text) as T
    } catch {
      throw new PgrstError(res.status, {
        message: 'PostgREST returned a non-JSON response body',
      })
    }
  }

  async request<T = unknown>(path: string, options: PgrstRequestOptions = {}): Promise<T> {
    let res = await this.fetchRaw(path, options)
    if (!res.ok) {
      await this.throwForErrorResponse(res)
    }
    return this.parseJsonResponse<T>(res)
  }

  select<V extends keyof ApiViews>(
    view: V,
    params?: PgrstSelectParams,
    options?: PgrstRequestOptions,
  ): Promise<ApiViews[V][]>
  select<T = unknown>(
    view: string,
    params?: PgrstSelectParams,
    options?: PgrstRequestOptions,
  ): Promise<T[]>
  select<T = unknown>(
    view: string,
    params?: PgrstSelectParams,
    options: PgrstRequestOptions = {},
  ): Promise<T[]> {
    let path = this.buildSelectPath(view, params)
    return this.request<T[]>(path, { ...options, method: 'GET' })
  }

  selectWithCount<V extends keyof ApiViews>(
    view: V,
    params?: PgrstSelectParams,
    options?: PgrstRequestOptions,
  ): Promise<PgrstCountedResult<ApiViews[V]>>
  selectWithCount<T = unknown>(
    view: string,
    params?: PgrstSelectParams,
    options?: PgrstRequestOptions,
  ): Promise<PgrstCountedResult<T>>
  async selectWithCount<T = unknown>(
    view: string,
    params?: PgrstSelectParams,
    options: PgrstRequestOptions = {},
  ): Promise<PgrstCountedResult<T>> {
    let path = this.buildSelectPath(view, params)
    let res = await this.fetchRaw(
      path,
      { ...options, method: 'GET' },
      { Prefer: 'count=exact' },
    )
    if (res.status === 416) {
      let total = parseContentRangeTotal(res.headers.get('content-range'), 0)
      return { items: [], total }
    }
    if (!res.ok) {
      await this.throwForErrorResponse(res)
    }
    let items = (await this.parseJsonResponse<T[]>(res)) ?? []
    let total = parseContentRangeTotal(res.headers.get('content-range'), items.length)
    return { items, total }
  }

  selectPage<V extends keyof ApiViews>(
    view: V,
    params?: PgrstSelectParams,
    page?: PgrstPageOptions,
    options?: PgrstRequestOptions,
  ): Promise<PgrstPageResult<ApiViews[V]>>
  selectPage<T = unknown>(
    view: string,
    params?: PgrstSelectParams,
    page?: PgrstPageOptions,
    options?: PgrstRequestOptions,
  ): Promise<PgrstPageResult<T>>
  async selectPage<T = unknown>(
    view: string,
    params?: PgrstSelectParams,
    page: PgrstPageOptions = {},
    options: PgrstRequestOptions = {},
  ): Promise<PgrstPageResult<T>> {
    let cursorColumn = page.cursorColumn ?? 'id'
    if (!/^[a-zA-Z_][a-zA-Z0-9_]*$/.test(cursorColumn)) {
      throw new Error(`Invalid cursor column identifier: ${cursorColumn}`)
    }
    let direction = page.direction ?? 'desc'
    let rawSize = page.pageSize ?? 50
    let pageSize = Math.max(1, Math.min(500, Math.trunc(rawSize)))

    let entries: Array<[string, string]> = []
    if (params) {
      if (Array.isArray(params)) {
        for (let [k, v] of params) {
          if (k !== 'limit' && k !== 'offset' && k !== 'order') entries.push([k, v])
        }
      } else {
        for (let [k, v] of Object.entries(params)) {
          if (k === 'limit' || k === 'offset' || k === 'order') continue
          if (typeof v === 'string') {
            entries.push([k, v])
          } else {
            for (let item of v) entries.push([k, item])
          }
        }
      }
    }

    let orderExpr =
      cursorColumn === 'id'
        ? `id.${direction}`
        : `${cursorColumn}.${direction},id.${direction}`
    entries.push(['order', orderExpr])
    if (page.cursor) {
      let op = direction === 'desc' ? 'lt' : 'gt'
      entries.push([cursorColumn, `${op}.${page.cursor}`])
    }
    entries.push(['limit', String(pageSize + 1)])

    let rows = await this.select<T>(view, entries, options)
    let hasMore = rows.length > pageSize
    let items = hasMore ? rows.slice(0, pageSize) : rows
    let lastRow = items.length > 0 ? (items[items.length - 1] as Record<string, unknown>) : null
    let rawNext = hasMore && lastRow ? lastRow[cursorColumn] : null
    let nextCursor = rawNext !== null && rawNext !== undefined ? String(rawNext) : null
    return { items, nextCursor, hasMore }
  }

  rpc<R extends keyof ApiRpcs>(
    fn: R,
    args: ApiRpcs[R]['args'],
    options?: PgrstRequestOptions,
  ): Promise<ApiRpcs[R]['result']>
  rpc<T = unknown>(
    fn: string,
    args?: Record<string, unknown>,
    options?: PgrstRequestOptions,
  ): Promise<T>
  rpc<T = unknown>(
    fn: string,
    args: Record<string, unknown> = {},
    options: PgrstRequestOptions = {},
  ): Promise<T> {
    if (!/^[a-zA-Z_][a-zA-Z0-9_]*$/.test(fn)) {
      throw new Error(`Invalid PostgREST RPC identifier: ${fn}`)
    }
    return this.request<T>(`/rpc/${fn}`, {
      ...options,
      method: 'POST',
      body: args,
    })
  }
}

/**
 * Formats a scalar value as a PostgREST `eq.` filter.
 * Note: URL encoding is handled by `URLSearchParams`; this helper does not
 * escape PostgREST logical-operator delimiters inside `or=(...)` / `and=(...)`.
 */
export function pgrstEq(value: string | number | boolean): string {
  return `eq.${String(value)}`
}

/** Safely formats a PostgREST `in.(...)` filter, quoting values containing reserved characters. */
export function pgrstIn(values: readonly (string | number)[]): string {
  let encoded = values.map((v) => {
    let s = String(v)
    return /[,()."\\\s]/.test(s) ? `"${s.replace(/\\/g, '\\\\').replace(/"/g, '\\"')}"` : s
  })
  return `in.(${encoded.join(',')})`
}
