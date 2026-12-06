export type LogLevel = 'debug' | 'info' | 'warn' | 'error'

export type LogFields = Record<string, unknown>

const MAX_CAUSE_DEPTH = 4

interface SerializedNestedError {
  name: string
  message: string
  code?: string | number
  status?: number
  address?: string
  port?: number
  stack?: string
  cause?: unknown
  errors?: unknown[]
}

function extractErrorMeta(error: Error): Pick<SerializedNestedError, 'code' | 'status' | 'address' | 'port'> {
  let raw = error as Error & {
    code?: unknown
    status?: unknown
    statusCode?: unknown
    address?: unknown
    port?: unknown
  }
  let meta: Pick<SerializedNestedError, 'code' | 'status' | 'address' | 'port'> = {}
  if (typeof raw.code === 'string' || typeof raw.code === 'number') {
    meta.code = raw.code
  }
  let status = typeof raw.status === 'number' ? raw.status : raw.statusCode
  if (typeof status === 'number') {
    meta.status = status
  }
  if (typeof raw.address === 'string') {
    meta.address = raw.address
  }
  if (typeof raw.port === 'number') {
    meta.port = raw.port
  }
  return meta
}

function serializeCauseValue(value: unknown, depth: number, seen: WeakSet<object>): unknown {
  if (!(value instanceof Error)) {
    return typeof value === 'object' && value !== null ? String(value) : value
  }
  if (seen.has(value)) {
    return `[Circular Error: ${value.name}: ${value.message}]`
  }
  if (depth >= MAX_CAUSE_DEPTH) {
    return `${value.name}: ${value.message}`
  }
  seen.add(value)
  let meta = extractErrorMeta(value)
  let out: SerializedNestedError = {
    name: value.name,
    message: value.message,
    ...meta,
    ...(value.stack ? { stack: value.stack } : {}),
  }
  if ('cause' in value && value.cause !== undefined) {
    out.cause = serializeCauseValue(value.cause, depth + 1, seen)
  }
  let aggregate = value as Error & { errors?: unknown }
  if (Array.isArray(aggregate.errors) && aggregate.errors.length > 0) {
    out.errors = aggregate.errors.map((inner) => serializeCauseValue(inner, depth + 1, seen))
  }
  return out
}

function serializeError(error: unknown): LogFields {
  if (!(error instanceof Error)) {
    return { error: String(error) }
  }
  let seen = new WeakSet<object>([error])
  let meta = extractErrorMeta(error)
  let fields: LogFields = {
    errorName: error.name,
    errorMessage: error.message,
    ...(meta.code !== undefined ? { errorCode: meta.code } : {}),
    ...(meta.status !== undefined ? { errorStatus: meta.status } : {}),
    ...(meta.address !== undefined ? { errorAddress: meta.address } : {}),
    ...(meta.port !== undefined ? { errorPort: meta.port } : {}),
    ...(error.stack ? { errorStack: error.stack } : {}),
  }
  if ('cause' in error && error.cause !== undefined) {
    fields.errorCause = serializeCauseValue(error.cause, 1, seen)
  }
  let aggregate = error as Error & { errors?: unknown }
  if (Array.isArray(aggregate.errors) && aggregate.errors.length > 0) {
    fields.errorErrors = aggregate.errors.map((inner) => serializeCauseValue(inner, 1, seen))
  }
  return fields
}

function safeJsonStringify(value: unknown): string {
  try {
    return JSON.stringify(value)
  } catch {
    let ancestors: object[] = []
    return JSON.stringify(value, function (_key, val) {
      if (typeof val === 'bigint') {
        return val.toString()
      }
      if (typeof val === 'object' && val !== null) {
        let holderIndex = ancestors.indexOf(this)
        if (holderIndex !== -1) {
          ancestors.length = holderIndex + 1
        }
        if (ancestors.includes(val)) {
          return '[Circular]'
        }
        ancestors.push(val)
      }
      return val
    })
  }
}

function formatCauseLines(cause: unknown, indent = '  '): string[] {
  if (cause === undefined || cause === null) return []
  if (typeof cause !== 'object') {
    return [`${indent}Caused by: ${String(cause)}`]
  }
  let err = cause as Partial<SerializedNestedError>
  let details: string[] = []
  if (err.code !== undefined) details.push(`code=${err.code}`)
  if (err.address !== undefined) {
    details.push(err.port !== undefined ? `target=${err.address}:${err.port}` : `address=${err.address}`)
  }
  let suffix = details.length > 0 ? ` (${details.join(' ')})` : ''
  let header = `${indent}Caused by: ${err.name ?? 'Error'}: ${err.message ?? ''}${suffix}`
  let lines = [header]
  if (Array.isArray(err.errors)) {
    for (let inner of err.errors) {
      lines.push(...formatCauseLines(inner, `${indent}  `))
    }
  }
  if (err.cause !== undefined) {
    lines.push(...formatCauseLines(err.cause, `${indent}  `))
  }
  return lines
}

/** Formats a structured log entry for human reading in interactive dev terminals. */
export function formatPrettyLog(entry: LogFields): string {
  let time = typeof entry.timestamp === 'string' ? entry.timestamp.slice(11, 19) : ''
  let level = String(entry.level ?? 'info').toUpperCase().padEnd(5)
  let event = String(entry.event ?? 'log')
  let inlineFields: string[] = []
  for (let [k, v] of Object.entries(entry)) {
    if (
      k === 'timestamp' ||
      k === 'level' ||
      k === 'event' ||
      k === 'errorStack' ||
      k === 'errorCause' ||
      k === 'errorErrors' ||
      v === undefined
    ) {
      continue
    }
    inlineFields.push(`${k}=${typeof v === 'string' ? v : safeJsonStringify(v)}`)
  }
  let head = `[${time}] ${level} ${event}${inlineFields.length > 0 ? ` ${inlineFields.join(' ')}` : ''}`
  let extraLines: string[] = []
  if (typeof entry.errorStack === 'string') {
    extraLines.push(
      ...entry.errorStack
        .split('\n')
        .map((line) => `  ${line}`),
    )
  }
  if (Array.isArray(entry.errorErrors)) {
    for (let inner of entry.errorErrors) {
      extraLines.push(...formatCauseLines(inner))
    }
  }
  if (entry.errorCause !== undefined) {
    extraLines.push(...formatCauseLines(entry.errorCause))
  }
  return extraLines.length > 0 ? `${head}\n${extraLines.join('\n')}` : head
}

function shouldPrettyPrint(level: LogLevel): boolean {
  if (process.env.NODE_ENV !== 'development') return false
  return level === 'error' || level === 'warn' ? Boolean(process.stderr?.isTTY) : Boolean(process.stdout?.isTTY)
}

function shouldSuppressLog(): boolean {
  return (
    process.env.NODE_ENV === 'test' &&
    process.env.MMS_LOG_LEVEL?.trim().toLowerCase() === 'silent'
  )
}

export function log(
  level: LogLevel,
  event: string,
  fields: LogFields = {},
): void {
  if (shouldSuppressLog()) return

  let entry: LogFields = {
    timestamp: new Date().toISOString(),
    level,
    event,
    ...fields,
  }

  let line = shouldPrettyPrint(level) ? formatPrettyLog(entry) : safeJsonStringify(entry)
  if (level === 'error') {
    console.error(line)
  } else if (level === 'warn') {
    console.warn(line)
  } else if (level === 'info') {
    console.info(line)
  } else {
    console.debug(line)
  }
}

export function logError(
  event: string,
  error: unknown,
  fields: LogFields = {},
): void {
  log('error', event, { ...fields, ...serializeError(error) })
}
