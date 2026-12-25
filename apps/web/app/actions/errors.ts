// Centralised lossy error mapping for user-facing responses (R3.4, R4.2).
//
// The database raises errors whose messages can carry schema names, function
// names and parameter values. Echoing them into an HTTP response discloses
// internals to unauthenticated callers, so controllers must never interpolate
// `err.message` into a response body. Details are logged server-side instead.
//
// Conforms to RFC 9457 Problem Details for HTTP APIs (application/problem+json).

import type { AnyRequestContext } from './context.ts'
import { getRequestId } from './context.ts'
import { logAuthEvent } from '../auth/service.ts'
import { ValidationError } from './validation.ts'
import { logError } from '../logger.ts'

const AUTHZ_DENIAL_EVENT_BY_TOKEN: Array<[RegExp, string]> = [
  [/\bout_of_scope\b/i, 'authz.denied.out_of_scope'],
  [/\bbreak_glass_forbidden_operation\b/i, 'authz.denied.break_glass_forbidden'],
  [/\binsufficient_authority\b/i, 'authz.denied.insufficient_authority'],
  [/\brole_not_eligible\b/i, 'authz.denied.role_not_eligible'],
]

// S-3: Bounded per-(user, event, minute) rate limiter so an authz-denial flood
// cannot exhaust the auth_gateway pool.
const DENIAL_RATE_WINDOW_MS = 60_000
const DENIAL_RATE_LIMIT_PER_MIN = 10
const DENIAL_RATE_MAX_KEYS = 5_000
const denialRateBuckets = new Map<string, { windowStart: number; count: number }>()
const persistedDenialErrors = new WeakSet<object>()

function allowDenialAuditWrite(userKey: string, eventType: string, now = Date.now()): boolean {
  let key = `${userKey}:${eventType}`
  let entry = denialRateBuckets.get(key)
  if (!entry || now - entry.windowStart >= DENIAL_RATE_WINDOW_MS) {
    if (denialRateBuckets.size >= DENIAL_RATE_MAX_KEYS && !denialRateBuckets.has(key)) {
      let oldest = denialRateBuckets.keys().next().value
      if (oldest !== undefined) denialRateBuckets.delete(oldest)
    }
    denialRateBuckets.set(key, { windowStart: now, count: 1 })
    return true
  }
  if (entry.count >= DENIAL_RATE_LIMIT_PER_MIN) return false
  entry.count += 1
  return true
}

export interface ParsedDenialDetail {
  eventType: string
  meta: Record<string, unknown>
}

export function parseStructuredDenialDetail(error: unknown): ParsedDenialDetail | null {
  let err = error as { code?: string; message?: string; details?: string; status?: number } | null | undefined
  if (!err || (err.code !== '42501' && err.code !== 'MMS01' && err.status !== 403)) return null

  if (typeof err.details === 'string' && err.details.trim().startsWith('{')) {
    try {
      let parsed = JSON.parse(err.details) as Record<string, unknown>
      if (parsed && typeof parsed.event_type === 'string' && parsed.event_type.length > 0) {
        let { event_type, ...rest } = parsed
        return { eventType: event_type, meta: rest }
      }
    } catch {
      // Fall through to legacy token matching
    }
  }

  let message = String(err.message ?? '')
  let matched = AUTHZ_DENIAL_EVENT_BY_TOKEN.find(([re]) => re.test(message))
  if (!matched) return null
  return { eventType: matched[1], meta: {} }
}

/**
 * Best-effort durable denial audit record in a separate committed auth_gateway tx
 * so PostgreSQL rollbacks on RAISE EXCEPTION cannot erase security-denial evidence (S-3).
 */
export function persistRolledBackAuthzDenial(context: AnyRequestContext, error: unknown): void {
  if (error && typeof error === 'object') {
    if (persistedDenialErrors.has(error)) return
  }
  let parsed = parseStructuredDenialDetail(error)
  if (!parsed) return
  if (error && typeof error === 'object') {
    persistedDenialErrors.add(error)
  }

  let sessionAuth = (() => {
    try {
      let ctxLike = context as { get?: (k: string) => unknown; session?: unknown } | null | undefined
      let session = (ctxLike?.get?.('session') ?? ctxLike?.session) as { get?: (k: string) => unknown } | undefined
      return session?.get?.('auth') as { userId?: string; activeRole?: string } | undefined
    } catch {
      return undefined
    }
  })()
  let path = (() => {
    try {
      let url = (context as { request?: { url?: string } } | null | undefined)?.request?.url
      return url ? new URL(url).pathname : undefined
    } catch {
      return undefined
    }
  })()

  let userKey = sessionAuth?.userId ?? 'anon'
  if (!allowDenialAuditWrite(userKey, parsed.eventType)) return

  void logAuthEvent(parsed.eventType, 'denied', sessionAuth?.userId ?? null, {
    ...parsed.meta,
    role: sessionAuth?.activeRole ?? null,
    path: path ?? null,
    request_id: getRequestId(context) ?? null,
  }).catch(() => {})
}

export type DomainErrorCode =
  | 'BAD_REQUEST'
  | 'UNAUTHORIZED'
  | 'FORBIDDEN'
  | 'NOT_FOUND'
  | 'CONFLICT'
  | 'VALIDATION_FAILED'
  | 'LOCKED'
  | 'PAYLOAD_TOO_LARGE'
  | 'SERVICE_UNAVAILABLE'
  | 'INTERNAL_ERROR'

interface DomainErrorMetadata {
  status: number
  title: string
  type: string
}

export const DOMAIN_ERROR_METADATA: Record<DomainErrorCode, DomainErrorMetadata> = {
  BAD_REQUEST: {
    status: 400,
    title: 'Bad Request',
    type: 'https://mms.local/problems/bad-request',
  },
  VALIDATION_FAILED: {
    status: 422,
    title: 'Validation Failed',
    type: 'https://mms.local/problems/validation-failed',
  },
  UNAUTHORIZED: {
    status: 401,
    title: 'Unauthorized',
    type: 'https://mms.local/problems/unauthorized',
  },
  FORBIDDEN: {
    status: 403,
    title: 'Forbidden',
    type: 'https://mms.local/problems/forbidden',
  },
  NOT_FOUND: {
    status: 404,
    title: 'Not Found',
    type: 'https://mms.local/problems/not-found',
  },
  CONFLICT: {
    status: 409,
    title: 'Conflict',
    type: 'https://mms.local/problems/conflict',
  },
  LOCKED: {
    status: 423,
    title: 'Resource Locked',
    type: 'https://mms.local/problems/locked',
  },
  PAYLOAD_TOO_LARGE: {
    status: 413,
    title: 'Payload Too Large',
    type: 'https://mms.local/problems/payload-too-large',
  },
  SERVICE_UNAVAILABLE: {
    status: 503,
    title: 'Service Unavailable',
    type: 'https://mms.local/problems/service-unavailable',
  },
  INTERNAL_ERROR: {
    status: 500,
    title: 'Internal Server Error',
    type: 'https://mms.local/problems/internal-error',
  },
}

const SQLSTATE_TO_DOMAIN_CODE: Record<string, DomainErrorCode> = {
  // Authorization / authentication
  '42501': 'FORBIDDEN',
  MMS01: 'FORBIDDEN',
  PT401: 'UNAUTHORIZED',
  PT403: 'FORBIDDEN',
  // Not found
  PGRST116: 'NOT_FOUND',
  P0002: 'NOT_FOUND',
  // Schema / RPC contract bugs must surface as 500 INTERNAL_ERROR (E-3)
  '42883': 'INTERNAL_ERROR',
  '42P01': 'INTERNAL_ERROR',
  PGRST202: 'INTERNAL_ERROR',
  PGRST204: 'INTERNAL_ERROR',
  // Transient DB / PostgREST availability failures -> 503 SERVICE_UNAVAILABLE (E-1)
  PGRST000: 'SERVICE_UNAVAILABLE',
  PGRST001: 'SERVICE_UNAVAILABLE',
  PGRST003: 'SERVICE_UNAVAILABLE',
  '57P01': 'SERVICE_UNAVAILABLE',
  '57P02': 'SERVICE_UNAVAILABLE',
  '57P03': 'SERVICE_UNAVAILABLE',
  '53300': 'SERVICE_UNAVAILABLE',
  '08000': 'SERVICE_UNAVAILABLE',
  '08003': 'SERVICE_UNAVAILABLE',
  '08006': 'SERVICE_UNAVAILABLE',
  ECONNREFUSED: 'SERVICE_UNAVAILABLE',
  ECONNRESET: 'SERVICE_UNAVAILABLE',
  ETIMEDOUT: 'SERVICE_UNAVAILABLE',
  UND_ERR_CONNECT_TIMEOUT: 'SERVICE_UNAVAILABLE',
  // Conflicts / constraints
  '23505': 'CONFLICT',
  '23P01': 'CONFLICT',
  '55P03': 'CONFLICT',
  '55000': 'CONFLICT',
  '40001': 'CONFLICT',
  // Validation / invalid parameters
  '23514': 'VALIDATION_FAILED',
  '23502': 'VALIDATION_FAILED',
  '23503': 'VALIDATION_FAILED',
  '22023': 'VALIDATION_FAILED',
  '22000': 'VALIDATION_FAILED',
  '22007': 'VALIDATION_FAILED',
  '22008': 'VALIDATION_FAILED',
  '22P02': 'VALIDATION_FAILED',
}

/** Maps any error to a stable domain error code. */
export function toDomainErrorCode(error: unknown): DomainErrorCode {
  if (error instanceof ValidationError) return 'VALIDATION_FAILED'

  let err = error as { status?: number; code?: string; name?: string; message?: string; cause?: { code?: string } } | null | undefined

  // E-3: Classify by SQLSTATE / PostgREST error code FIRST so PostgREST HTTP 400
  // responses carrying 42883/PGRST202/PGRST204 or 23505/40001 are not collapsed
  // into BAD_REQUEST.
  if (typeof err?.code === 'string' && SQLSTATE_TO_DOMAIN_CODE[err.code]) {
    return SQLSTATE_TO_DOMAIN_CODE[err.code]!
  }
  if (typeof err?.cause?.code === 'string' && SQLSTATE_TO_DOMAIN_CODE[err.cause.code]) {
    return SQLSTATE_TO_DOMAIN_CODE[err.cause.code]!
  }

  let name = err?.name ?? ''
  if (name === 'AbortError' || name === 'TimeoutError') return 'SERVICE_UNAVAILABLE'
  if (err?.status === 502 || err?.status === 503 || err?.status === 504) return 'SERVICE_UNAVAILABLE'

  if (err?.status === 400) return 'BAD_REQUEST'
  if (err?.status === 401 || name === 'UnauthorizedError') return 'UNAUTHORIZED'
  if (err?.status === 403 || name === 'ForbiddenError') return 'FORBIDDEN'
  if (err?.status === 404) return 'NOT_FOUND'
  if (err?.status === 409) return 'CONFLICT'
  if (err?.status === 413) return 'PAYLOAD_TOO_LARGE'
  if (err?.status === 422) return 'VALIDATION_FAILED'
  if (err?.status === 423) return 'LOCKED'

  return 'INTERNAL_ERROR'
}

/** Converts an HTTP status code to a domain error code when available. */
function statusToDomainCode(status: number): DomainErrorCode | undefined {
  switch (status) {
    case 400:
      return 'BAD_REQUEST'
    case 401:
      return 'UNAUTHORIZED'
    case 403:
      return 'FORBIDDEN'
    case 404:
      return 'NOT_FOUND'
    case 409:
      return 'CONFLICT'
    case 413:
      return 'PAYLOAD_TOO_LARGE'
    case 422:
      return 'VALIDATION_FAILED'
    case 423:
      return 'LOCKED'
    case 500:
      return 'INTERNAL_ERROR'
    case 502:
    case 503:
    case 504:
      return 'SERVICE_UNAVAILABLE'
    default:
      return undefined
  }
}

/** Converts a domain error code to an HTTP status code. */
export function domainCodeToStatus(code: DomainErrorCode): number {
  return DOMAIN_ERROR_METADATA[code]?.status ?? 500
}

/** Maps an unknown failure to a safe, generic user-facing message. */
export function safeActionError(error: unknown, fallback: string): string {
  let detail =
    error instanceof Error
      ? { name: error.name, message: error.message, code: (error as Error & { code?: unknown }).code }
      : { value: String(error) }

  logError('action_failed', error, detail)
  let code = error instanceof Error ? String((error as Error & { code?: unknown }).code ?? '') : ''
  let msg = error instanceof Error ? error.message : ''
  if (code === '40001' || msg.includes('stale_row_version') || msg.includes('expected_row_version_required')) {
    return 'This record was modified by another user. Please reload the page and try again.'
  }
  return fallback
}

/** RFC 9457 Problem Details object shape */
export interface ProblemDetails {
  type: string
  title: string
  status: number
  detail: string
  code: DomainErrorCode
  instance?: string
  correlationId?: string
  requestId?: string
  errors?: Record<string, string>
  [key: string]: unknown
}

export interface ProblemDetailsOptions {
  detail?: string
  fallbackMessage?: string
  title?: string
  type?: string
  status?: number
  code?: DomainErrorCode
  instance?: string
  correlationId?: string
  extra?: Record<string, unknown>
}

function redactProblemInstance(raw?: string): string | undefined {
  if (!raw) return undefined
  let pathname: string
  try {
    pathname = new URL(raw, 'http://localhost').pathname
  } catch {
    pathname = raw.split('?')[0]?.split('#')[0] ?? raw
  }
  return pathname
    .replace(/(\/reset-password\/)[^/]+/gi, '$1[redacted]')
    .replace(/(\/invite\/)[^/]+/gi, '$1[redacted]')
}

/**
 * Builds an RFC 9457 compliant Problem Details object from any error.
 * E-4: Spreads `options.extra` BEFORE canonical RFC 9457 fields so caller extensions
 * can never clobber `type`, `title`, `status`, `detail`, `code`, `instance`, or IDs.
 */
export function toProblemDetails(
  error: unknown,
  options?: ProblemDetailsOptions,
): ProblemDetails {
  let instance = redactProblemInstance(options?.instance)
  if (error instanceof ValidationError) {
    let meta = DOMAIN_ERROR_METADATA.VALIDATION_FAILED
    let correlationId = options?.correlationId
    let fieldErrors = error.fields ?? (error as ValidationError & { errors?: Record<string, string> }).errors ?? {}
    return {
      ...(options?.extra ?? {}),
      type: options?.type ?? meta.type,
      title: options?.title ?? meta.title,
      status: options?.status ?? meta.status,
      detail: options?.detail ?? options?.fallbackMessage ?? 'The submitted data failed validation.',
      code: 'VALIDATION_FAILED',
      instance,
      correlationId,
      requestId: correlationId,
      errors: fieldErrors,
      fields: fieldErrors,
      error: (typeof options?.extra?.error === 'string' ? options.extra.error : undefined) ?? 'validation_failed',
    }
  }

  let domainCode =
    options?.code ??
    (options?.status ? statusToDomainCode(options.status) : undefined) ??
    toDomainErrorCode(error)
  let meta = DOMAIN_ERROR_METADATA[domainCode] ?? DOMAIN_ERROR_METADATA.INTERNAL_ERROR
  let detail = options?.detail ?? options?.fallbackMessage ?? meta.title
  let correlationId = options?.correlationId

  return {
    ...(options?.extra ?? {}),
    type: options?.type ?? meta.type,
    title: options?.title ?? meta.title,
    status: options?.status ?? meta.status,
    detail,
    code: domainCode,
    instance,
    correlationId,
    requestId: correlationId,
    error: (typeof options?.extra?.error === 'string' ? options.extra.error : undefined) ?? domainCode.toLowerCase(),
  }
}

/**
 * Returns an HTTP response with Content-Type: application/problem+json conforming to RFC 9457.
 */
export function problemResponse(
  error: unknown,
  options?: ProblemDetailsOptions & { headers?: HeadersInit },
): Response {
  let problem = toProblemDetails(error, options)
  let correlationId = options?.correlationId ?? problem.correlationId

  let headers = new Headers(options?.headers)
  headers.set('Content-Type', 'application/problem+json; charset=utf-8')
  headers.set('Cache-Control', 'no-store')
  if (correlationId) {
    headers.set('X-Correlation-Id', correlationId)
    headers.set('X-Request-Id', correlationId)
  }

  return new Response(JSON.stringify(problem), {
    status: problem.status,
    headers,
  })
}

/** Returns a standard RFC 9457 Problem Details Response with the appropriate status code. */
export function actionErrorToResponse(
  error: unknown,
  fallbackMessage: string,
  correlationId?: string,
): Response {
  let domainCode = toDomainErrorCode(error)
  let status = domainCodeToStatus(domainCode)

  logError('action_error', error, {
    domainCode,
    status,
    correlationId: correlationId ?? 'none',
    errorType: error instanceof Error ? error.name : typeof error,
  })

  return problemResponse(error, {
    fallbackMessage,
    detail: fallbackMessage,
    correlationId,
    status,
  })
}

/**
 * Convenience helper to return an RFC 9457 Problem Details response automatically
 * drawing the correlation ID from the active RequestContext.
 */
export function actionProblemResponse(
  context: AnyRequestContext,
  error: unknown,
  options?: ProblemDetailsOptions & { headers?: HeadersInit },
): Response {
  persistRolledBackAuthzDenial(context, error)
  let correlationId = options?.correlationId ?? getRequestId(context)
  let instance = options?.instance ?? (context as { request?: { url?: string } } | null | undefined)?.request?.url
  return problemResponse(error, {
    correlationId,
    instance,
    ...options,
  })
}

/** Determines whether a request prefers or accepts JSON / Problem Details. */
export function isJsonOrProblemRequest(request?: Request | null): boolean {
  if (!request) return false
  let accept = request.headers.get('accept') ?? ''
  let contentType = request.headers.get('content-type') ?? ''
  return (
    accept.includes('application/problem+json') ||
    accept.includes('application/json') ||
    contentType.includes('application/json')
  )
}

export interface MutationProtocolOptions {
  privilegeResponse?: () => Response
  notFoundResponse?: () => Response
}

/**
 * Handles protocol-level mutation failures once, before a controller rebuilds
 * its HTML form or detail page.
 *
 * Returns null when the caller should continue with its domain-specific HTML
 * recovery. Explicit Response passthrough prevents catching Remix redirects or
 * other controller responses.
 */
export function mutationProtocolResponse(
  context: AnyRequestContext,
  error: unknown,
  options: MutationProtocolOptions = {},
): Response | null {
  if (error instanceof Response) return error
  persistRolledBackAuthzDenial(context, error)
  if (isJsonOrProblemRequest(context.request)) {
    return actionProblemResponse(context, error)
  }
  let kind = classifyActionError(error)
  if (kind === 'privilege' && options.privilegeResponse) {
    return options.privilegeResponse()
  }
  if (kind === 'not_found' && options.notFoundResponse) {
    return options.notFoundResponse()
  }
  return null
}

/** Coarse classification used to choose an HTTP status without string matching. */
type ActionErrorKind = 'conflict' | 'privilege' | 'not_found' | 'bad_request' | 'unknown'

/**
 * Classify a failure from the PostgREST client / gateway for status selection.
 * Derived directly from toDomainErrorCode to eliminate duplicate string/SQLSTATE tables.
 */
export function classifyActionError(error: unknown): ActionErrorKind {
  let domainCode = toDomainErrorCode(error)
  switch (domainCode) {
    case 'VALIDATION_FAILED':
    case 'BAD_REQUEST':
      return 'bad_request'
    case 'UNAUTHORIZED':
    case 'FORBIDDEN':
      return 'privilege'
    case 'NOT_FOUND':
      return 'not_found'
    case 'CONFLICT':
      return 'conflict'
    default:
      return 'unknown'
  }
}

/**
 * The HTTP status for a controller's recovered failure, derived from the same
 * classification the JSON response uses.
 * E-1: Internal errors (500) and upstream unavailability (503) are never masked
 * as 422 validation failures.
 */
export function actionStatusFor(error: unknown): number {
  let domainCode = toDomainErrorCode(error)
  return domainCodeToStatus(domainCode)
}

/**
 * E-5 / M-3: Redirects browser HTML form submissions back to `redirectTo` with a
 * flash error query parameter (`?error=...`) while JSON/Problem clients receive
 * a proper RFC 9457 Problem Details response.
 */
export function flashErrorResponse(
  context: AnyRequestContext,
  error: unknown,
  redirectTo: string,
  fallbackMessage: string,
): Response {
  let proto = mutationProtocolResponse(context, error)
  if (proto) return proto
  let safeMsg = safeActionError(error, fallbackMessage)
  let sep = redirectTo.includes('?') ? '&' : '?'
  return new Response(null, {
    status: 303,
    headers: {
      Location: `${redirectTo}${sep}error=${encodeURIComponent(safeMsg)}`,
      'Cache-Control': 'no-store',
    },
  })
}
