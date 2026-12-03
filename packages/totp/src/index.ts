import crypto from 'node:crypto'

// RFC 4648 base32, the encoding authenticator apps expect for a manually entered key.
const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'

const SECRET_BYTES = 20
const DIGITS = 6
export const PERIOD_SECONDS = 30

export function base32Encode(bytes: Buffer): string {
  let bits = 0
  let value = 0
  let out = ''
  for (let byte of bytes) {
    value = (value << 8) | byte
    bits += 8
    while (bits >= 5) {
      out += ALPHABET[(value >>> (bits - 5)) & 31]
      bits -= 5
    }
  }
  if (bits > 0) out += ALPHABET[(value << (5 - bits)) & 31]
  return out
}

const VALID_BASE32_MOD8 = new Set([0, 2, 4, 5, 7])

export function base32Decode(text: string): Buffer {
  let stripped = text.toUpperCase().replace(/[\s-]+/g, '')
  if (stripped.length === 0) return Buffer.alloc(0)

  let firstPad = stripped.indexOf('=')
  let clean = stripped
  if (firstPad >= 0) {
    if (stripped.length % 8 !== 0) throw new Error('invalid base32')
    let pad = stripped.slice(firstPad)
    if (!/^=+$/.test(pad)) throw new Error('invalid base32')
    clean = stripped.slice(0, firstPad)
    let expectedPad = (8 - (clean.length % 8)) % 8
    if (pad.length !== expectedPad || expectedPad === 0) throw new Error('invalid base32')
  }

  if (!VALID_BASE32_MOD8.has(clean.length % 8)) {
    throw new Error('invalid base32')
  }

  let bits = 0
  let value = 0
  let out: number[] = []
  for (let ch of clean) {
    let index = ALPHABET.indexOf(ch)
    if (index < 0) throw new Error('invalid base32')
    value = (value << 5) | index
    bits += 5
    if (bits >= 8) {
      out.push((value >>> (bits - 8)) & 255)
      bits -= 8
    }
  }
  if (bits > 0 && (value & ((1 << bits) - 1)) !== 0) {
    throw new Error('invalid base32')
  }
  return Buffer.from(out)
}

export function generateTotpSecret(): Buffer {
  return crypto.randomBytes(SECRET_BYTES)
}

export function buildOtpauthUri(options: { secret: string; accountName: string; issuer?: string }): string {
  let issuer = options.issuer ?? 'MMS'
  let label = encodeURIComponent(`${issuer}:${options.accountName}`)
  let params = new URLSearchParams({
    secret: options.secret,
    issuer,
    algorithm: 'SHA1',
    digits: String(DIGITS),
    period: String(PERIOD_SECONDS),
  })
  return `otpauth://totp/${label}?${params.toString()}`
}

export function formatSecretForDisplay(secret: string): string {
  return secret.match(/.{1,4}/g)?.join(' ') ?? secret
}

export function totpCode(secret: Buffer, step: number): string {
  if (!Number.isSafeInteger(step) || step < 0) {
    throw new RangeError('TOTP step must be a non-negative safe integer')
  }
  let counter = Buffer.alloc(8)
  counter.writeBigUInt64BE(BigInt(step))
  let mac = crypto.createHmac('sha1', secret).update(counter).digest()
  let offset = mac[mac.length - 1] & 15
  let binary = ((mac[offset] & 127) << 24) | ((mac[offset + 1] & 255) << 16) | ((mac[offset + 2] & 255) << 8) | (mac[offset + 3] & 255)
  return String(binary % 10 ** DIGITS).padStart(DIGITS, '0')
}

export type TotpVerifyResult =
  | { valid: true; step: number }
  | { valid: false; step: null }

export function verifyTotpCodeWithStep(
  secret: Buffer,
  code: string,
  options?: { nowMs?: number; step?: number; window?: number; lastUsedStep?: number | null },
): TotpVerifyResult {
  let normalized = code.trim()
  if (!/^\d{6}$/.test(normalized)) return { valid: false, step: null }
  let baseStep =
    options?.step ?? Math.floor((options?.nowMs ?? Date.now()) / 1000 / PERIOD_SECONDS)
  if (!Number.isSafeInteger(baseStep) || baseStep < 0) {
    throw new RangeError('TOTP step must be a non-negative safe integer')
  }
  let window = options?.window ?? 1
  if (!Number.isSafeInteger(window) || window < 0) {
    throw new RangeError('TOTP window must be a non-negative safe integer')
  }
  let lastUsedStep = options?.lastUsedStep ?? null
  let providedBuf = Buffer.from(normalized, 'utf8')
  let matchedStep: number | null = null
  for (let offset = -window; offset <= window; offset++) {
    let candidateStep = baseStep + offset
    if (candidateStep < 0) continue
    let expectedBuf = Buffer.from(totpCode(secret, candidateStep), 'utf8')
    let equal = crypto.timingSafeEqual(providedBuf, expectedBuf)
    if (equal && (lastUsedStep === null || candidateStep > lastUsedStep)) {
      matchedStep = candidateStep
    }
  }
  return matchedStep !== null ? { valid: true, step: matchedStep } : { valid: false, step: null }
}

export function verifyTotpCode(
  secret: Buffer,
  code: string,
  options?: { nowMs?: number; step?: number; window?: number; lastUsedStep?: number | null },
): boolean {
  return verifyTotpCodeWithStep(secret, code, options).valid
}
