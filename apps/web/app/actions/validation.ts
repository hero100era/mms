function isFileLike(val: unknown): boolean {
  return (
    val instanceof Blob ||
    (typeof val === 'object' && val !== null && typeof (val as { arrayBuffer?: unknown }).arrayBuffer === 'function')
  )
}

// Shared validation layer for action requests (R4.1).
// Prevents raw FormDataEntryValue or unexpected types from flowing into database RPCs.

export class ValidationError extends Error {
  readonly status = 422
  readonly fields: Record<string, string>

  constructor(fields: Record<string, string>, message = 'Validation failed') {
    super(message)
    this.name = 'ValidationError'
    this.fields = fields
  }
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

/** Ensures an input is a text string and never a File object or missing. */
export function ensureText(
  val: unknown,
  fieldName = 'field',
  options?: { minLength?: number; maxLength?: number; allowEmpty?: boolean },
): string {
  if (val === undefined || val === null) {
    if (options?.allowEmpty) return ''
    throw new ValidationError({ [fieldName]: `${fieldName} is required` })
  }
  if (isFileLike(val)) {
    throw new ValidationError({ [fieldName]: `${fieldName} must be a text value, not a file` })
  }
  let str = String(val).trim()
  if (!options?.allowEmpty && str.length === 0) {
    throw new ValidationError({ [fieldName]: `${fieldName} cannot be empty` })
  }
  if (options?.minLength && str.length < options.minLength) {
    throw new ValidationError({
      [fieldName]: `${fieldName} must be at least ${options.minLength} characters`,
    })
  }
  if (options?.maxLength && str.length > options.maxLength) {
    throw new ValidationError({
      [fieldName]: `${fieldName} cannot exceed ${options.maxLength} characters`,
    })
  }
  return str
}

export function requireText(form: FormData, name: string, options?: { minLength?: number; maxLength?: number }): string {
  return ensureText(form.get(name), name, options)
}

export function optionalText(form: FormData, name: string, maxLength = 1000): string | null {
  return validateOptionalString(form.get(name), name, maxLength)
}

export function requireUuid(form: FormData, name: string): string {
  return validateUuid(form.get(name), name)
}

export function optionalUuid(form: FormData, name: string): string | null {
  return validateOptionalUuid(form.get(name), name)
}

export function requireEmail(form: FormData, name: string): string {
  return validateEmail(form.get(name), name)
}

export function safeFormText(form: FormData, name: string): string {
  let val = form.get(name)
  if (typeof val !== 'string') return ''
  return val.trim()
}

export function requireEnum<T extends string>(form: FormData, name: string, allowed: readonly T[]): T {
  return validateEnum(form.get(name), allowed, name)
}

export function requireBoundedReason(form: FormData, name: string, minLen?: number, maxLen?: number): string {
  return validateReason(form.get(name), minLen, maxLen, name)
}

export function requireRowVersion(form: FormData, name = 'row_version'): number {
  return validateInteger(form.get(name), name, { min: 1 })
}

export function optionalInteger(
  form: FormData,
  name: string,
  options: { min?: number; max?: number; defaultValue: number },
): number
export function optionalInteger(
  form: FormData,
  name: string,
  options?: { min?: number; max?: number },
): number | null
export function optionalInteger(
  form: FormData,
  name: string,
  options?: { min?: number; max?: number; defaultValue?: number },
): number | null {
  let val = form.get(name)
  if (val === undefined || val === null || (typeof val === 'string' && val.trim() === '')) {
    return options?.defaultValue ?? null
  }
  return validateInteger(val, name, options)
}

/** Validates and canonicalizes a UUID. */
export function validateUuid(val: unknown, fieldName = 'id'): string {
  let text = ensureText(val, fieldName)
  if (!UUID_RE.test(text)) {
    throw new ValidationError({ [fieldName]: `${fieldName} must be a valid UUID` })
  }
  return text.toLowerCase()
}

/** Validates an optional UUID, returning null if empty or undefined. */
export function validateOptionalUuid(val: unknown, fieldName = 'id'): string | null {
  if (val === undefined || val === null) return null
  if (isFileLike(val)) {
    throw new ValidationError({ [fieldName]: `${fieldName} must be a text value, not a file` })
  }
  let text = String(val).trim()
  if (text.length === 0) return null
  if (!UUID_RE.test(text)) {
    throw new ValidationError({ [fieldName]: `${fieldName} must be a valid UUID` })
  }
  return text.toLowerCase()
}

/** Normalizes and validates an email address. */
export function validateEmail(val: unknown, fieldName = 'email'): string {
  let text = ensureText(val, fieldName, { minLength: 3, maxLength: 254 }).toLowerCase()
  if (!EMAIL_RE.test(text)) {
    throw new ValidationError({ [fieldName]: 'Invalid email address format' })
  }
  return text
}

/**
 * Parses and validates an optional list of email addresses separated by ";" or ",".
 * Returns normalized, deduplicated lowercase email addresses, or [] when blank.
 */
export function validateEmailList(
  val: unknown,
  fieldName = 'additional_emails',
  options?: { maxLength?: number; maxEmails?: number },
): string[] {
  let maxLength = options?.maxLength ?? 2000
  let maxEmails = options?.maxEmails ?? 20
  let raw = validateOptionalString(val, fieldName, maxLength)
  if (!raw) return []

  let parts = raw
    .split(/[;,]+/)
    .map((part) => part.trim())
    .filter((part) => part.length > 0)

  if (parts.length === 0) {
    throw new ValidationError({
      [fieldName]: 'Enter valid email addresses separated by ";" or ",", or leave the field blank',
    })
  }
  if (parts.length > maxEmails) {
    throw new ValidationError({
      [fieldName]: `Additional email addresses cannot exceed ${maxEmails} recipients`,
    })
  }

  let normalized: string[] = []
  let seen = new Set<string>()
  for (let part of parts) {
    let email = part.toLowerCase()
    if (email.length < 3 || email.length > 254 || !EMAIL_RE.test(email)) {
      throw new ValidationError({
        [fieldName]: 'Invalid additional email address format. Separate multiple addresses with ";" or ",".',
      })
    }
    if (!seen.has(email)) {
      seen.add(email)
      normalized.push(email)
    }
  }
  return normalized
}

/** Validates an audit or change reason string with strict length boundaries. */
export function validateReason(
  val: unknown,
  minLen = 3,
  maxLen = 500,
  fieldName = 'reason',
): string {
  return ensureText(val, fieldName, { minLength: minLen, maxLength: maxLen })
}

/** Validates that an input matches an allowed set of enum values. */
export function validateEnum<T extends string>(
  val: unknown,
  allowed: readonly T[],
  fieldName = 'value',
): T {
  let text = ensureText(val, fieldName)
  if (!allowed.includes(text as T)) {
    throw new ValidationError({
      [fieldName]: `Invalid ${fieldName}; allowed: ${allowed.join(', ')}`,
    })
  }
  return text as T
}

/** Validates an optional text field, returning null if empty. */
export function validateOptionalString(
  val: unknown,
  fieldName = 'field',
  maxLength = 1000,
): string | null {
  if (val === undefined || val === null) return null
  if (isFileLike(val)) {
    throw new ValidationError({ [fieldName]: `${fieldName} must be a text value, not a file` })
  }
  let text = String(val).trim()
  if (text.length === 0) return null
  if (text.length > maxLength) {
    throw new ValidationError({ [fieldName]: `${fieldName} cannot exceed ${maxLength} characters` })
  }
  return text
}

/** Validates integer values within boundaries. */
export function validateInteger(
  val: unknown,
  fieldName = 'value',
  options?: { min?: number; max?: number; defaultValue?: number },
): number {
  if (isFileLike(val)) {
    throw new ValidationError({ [fieldName]: `${fieldName} must be an integer, not a file` })
  }
  if (val === undefined || val === null || String(val).trim() === '') {
    if (options?.defaultValue !== undefined) return options.defaultValue
    throw new ValidationError({ [fieldName]: `${fieldName} is required` })
  }
  let trimmed = String(val).trim()
  if (!/^-?\d+$/.test(trimmed)) {
    throw new ValidationError({ [fieldName]: `${fieldName} must be an integer` })
  }
  let num = Number(trimmed)
  if (!Number.isSafeInteger(num)) {
    throw new ValidationError({ [fieldName]: `${fieldName} must be an integer` })
  }
  if (options?.min !== undefined && num < options.min) {
    throw new ValidationError({ [fieldName]: `${fieldName} cannot be less than ${options.min}` })
  }
  if (options?.max !== undefined && num > options.max) {
    throw new ValidationError({ [fieldName]: `${fieldName} cannot exceed ${options.max}` })
  }
  return num
}

/** Clamps pagination parameters to safe defaults. */
export function validatePagination(
  limitVal?: unknown,
  offsetVal?: unknown,
  maxLimit = 100,
  defaultLimit = 20,
): { limit: number; offset: number } {
  let limit = validateInteger(limitVal, 'limit', { min: 1, max: maxLimit, defaultValue: defaultLimit })
  let offset = validateInteger(offsetVal, 'offset', { min: 0, defaultValue: 0 })
  return { limit, offset }
}

/** Safe filename validator rejecting path traversal, control chars, and reserved names. */
export function validateFilename(val: unknown, fieldName = 'file_name'): string {
  let name = ensureText(val, fieldName, { minLength: 1, maxLength: 255 })
  if (
    name.includes('/') ||
    name.includes('\\') ||
    name.includes('..') ||
    /[\x00-\x1f\x7f"';]/.test(name) ||
    /^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$/i.test(name)
  ) {
    throw new ValidationError({ [fieldName]: 'Invalid filename: disallowed characters or reserved name' })
  }
  return name
}

const ISO_DATE_RE = /^\d{4}-\d{2}-\d{2}$/

export function validateIsoDate(value: string, fieldName: string): string {
  if (!ISO_DATE_RE.test(value)) {
    throw new ValidationError({ [fieldName]: `${fieldName} must be in YYYY-MM-DD format.` })
  }
  let [year, month, day] = value.split('-').map(Number)
  let date = new Date(Date.UTC(year!, month! - 1, day!))
  if (
    Number.isNaN(date.getTime()) ||
    date.getUTCFullYear() !== year ||
    date.getUTCMonth() !== month! - 1 ||
    date.getUTCDate() !== day
  ) {
    throw new ValidationError({ [fieldName]: `${fieldName} must be a valid calendar date.` })
  }
  return value
}

export function validateOptionalIsoDate(value: string | null, fieldName: string): string | null {
  if (!value) return null
  return validateIsoDate(value, fieldName)
}

const BARE_DATETIME_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?$/
const MONEY_AMOUNT_RE = /^\d{1,12}(?:\.\d{1,2})?$/
const ISO_CURRENCY_RE = /^[A-Z]{3}$/

/**
 * M-2 / C-1: Parses a datetime string as UTC ISO-8601.
 * Bare `datetime-local` values (without offset) are interpreted explicitly as UTC.
 */
export function parseUtcDateTime(raw: string, fieldName = 'date'): string {
  let trimmed = raw.trim()
  let d = BARE_DATETIME_RE.test(trimmed) ? new Date(`${trimmed}Z`) : new Date(trimmed)
  if (Number.isNaN(d.getTime())) {
    throw new ValidationError({ [fieldName]: `Invalid date/time format for ${fieldName}` })
  }
  return d.toISOString()
}

export function parseOptionalUtcDateTime(raw: string | null, fieldName = 'date'): string | null {
  if (!raw || raw.trim() === '') return null
  return parseUtcDateTime(raw, fieldName)
}

/**
 * C-1 / D-4: Parses an attendance datetime with an optional UTC offset (in minutes,
 * e.g. +480 for UTC+8) and preserves the surveyor's local calendar date (`YYYY-MM-DD`)
 * so survey/certificate completion dates never drift across the UTC midnight boundary.
 */
export function parseLocalDateTimeWithOffset(
  raw: string,
  utcOffsetMinutes: number | null = null,
  fieldName = 'date',
): { isoUtc: string; localDate: string } {
  let trimmed = raw.trim()
  if (BARE_DATETIME_RE.test(trimmed)) {
    let localDate = validateIsoDate(trimmed.slice(0, 10), fieldName)
    let baseUtcMs = Date.parse(`${trimmed}Z`)
    if (Number.isNaN(baseUtcMs)) {
      throw new ValidationError({ [fieldName]: `Invalid date/time format for ${fieldName}` })
    }
    let offsetMin = utcOffsetMinutes ?? 0
    if (!Number.isInteger(offsetMin) || offsetMin < -720 || offsetMin > 840) {
      throw new ValidationError({ utc_offset_minutes: 'UTC offset must be between -720 and +840 minutes' })
    }
    let isoUtc = new Date(baseUtcMs - offsetMin * 60_000).toISOString()
    return { isoUtc, localDate }
  }
  let d = new Date(trimmed)
  if (Number.isNaN(d.getTime())) {
    throw new ValidationError({ [fieldName]: `Invalid date/time format for ${fieldName}` })
  }
  let localDateMatch = trimmed.match(/^(\d{4}-\d{2}-\d{2})/)
  let localDate = localDateMatch ? validateIsoDate(localDateMatch[1]!, fieldName) : d.toISOString().slice(0, 10)
  return { isoUtc: d.toISOString(), localDate }
}

/**
 * C-7: Validates a non-negative monetary amount as an exact decimal string (up to 2dp)
 * to avoid IEEE-754 floating-point drift before handing off to PostgreSQL `numeric`.
 */
export function parseMoneyAmount(raw: unknown, fieldName = 'amount'): string {
  let text = ensureText(raw, fieldName, { maxLength: 16 })
  if (!MONEY_AMOUNT_RE.test(text)) {
    throw new ValidationError({
      [fieldName]: `${fieldName} must be a non-negative decimal with at most 2 decimal places`,
    })
  }
  return text
}

/** C-7: Validates an ISO-4217 3-letter currency code. */
export function parseIsoCurrency(raw: unknown, fieldName = 'currency', fallback = 'USD'): string {
  if (raw === undefined || raw === null || (typeof raw === 'string' && raw.trim() === '')) {
    return fallback
  }
  let text = ensureText(raw, fieldName, { minLength: 3, maxLength: 3 }).toUpperCase()
  if (!ISO_CURRENCY_RE.test(text)) {
    throw new ValidationError({ [fieldName]: `${fieldName} must be a 3-letter ISO currency code` })
  }
  return text
}

/**
 * Parse an optional finite number from FormData or raw string input, throwing ValidationError
 * on invalid syntax, non-integer (when opts.integer is true), or out-of-range values.
 */
export function optionalNumber(
  source: FormData | FormDataEntryValue | string | null | undefined,
  field: string,
  opts?: { min?: number; max?: number; integer?: boolean },
): number | null {
  let raw = source instanceof FormData ? source.get(field) : source
  if (raw === null || raw === undefined) return null
  if (typeof raw !== 'string') {
    throw new ValidationError({ [field]: `Invalid number for ${field}` })
  }
  let trimmed = raw.trim()
  if (!trimmed) return null
  let n = Number(trimmed)
  if (!Number.isFinite(n)) {
    throw new ValidationError({ [field]: `Invalid number for ${field}` })
  }
  if (opts?.integer && !Number.isInteger(n)) {
    throw new ValidationError({ [field]: `Must be a whole number for ${field}` })
  }
  if (opts?.min !== undefined && n < opts.min) {
    throw new ValidationError({ [field]: `Must be at least ${opts.min}` })
  }
  if (opts?.max !== undefined && n > opts.max) {
    throw new ValidationError({ [field]: `Must be at most ${opts.max}` })
  }
  return n
}
