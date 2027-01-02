import { isProductionEnv } from '../env.ts'
import { csp } from 'remix/middleware/csp'

// The enforced policy for HTML documents. `csp()` mints a fresh 128-bit nonce per
// request; `render()` stamps that nonce onto generated import maps, module
// preloads and CSS mixin <style> tags, so inline first-party resources remain
// executable without any 'unsafe-inline' allowance for scripts.
//
// Stage 2 (R1.3) & Stage 0 (R0) of docs/plans/README.md.
function getFormActionOrigins(): string[] {
  let origins = new Set<string>([
    "'self'",
    'https://login.microsoftonline.com',
    'https://accounts.google.com',
  ])
  for (let raw of [process.env.MMS_ENTRA_AUTHORITY, process.env.MMS_GOOGLE_AUTHORITY]) {
    if (!raw) continue
    try {
      let parsed = new URL(raw)
      if (parsed.protocol === 'https:' || (parsed.protocol === 'http:' && !isProductionEnv())) {
        origins.add(parsed.origin)
      }
    } catch {
      // Ignore malformed authority URLs
    }
  }
  return Array.from(origins)
}

function getConnectSrcOrigins(): string[] {
  let origins = new Set<string>(["'self'"])
  let storageEndpoint = process.env.AZURE_STORAGE_ENDPOINT
  if (storageEndpoint) {
    try {
      let parsed = new URL(storageEndpoint)
      if (parsed.protocol === 'https:' || (parsed.protocol === 'http:' && !isProductionEnv())) {
        origins.add(parsed.origin)
      }
    } catch {
      // Ignore malformed storage endpoint URLs
    }
  } else if (process.env.AZURITE_ENABLED === '1' && !isProductionEnv()) {
    origins.add('http://127.0.0.1:10000')
  }
  return Array.from(origins)
}

export function contentSecurityPolicy() {
  return csp({
    policy({ nonce }) {
      return {
        defaultSrc: ["'self'"],
        scriptSrc: ["'self'", `'nonce-${nonce}'`],
        styleSrc: ["'self'", `'nonce-${nonce}'`],
        imgSrc: ["'self'"],
        fontSrc: ["'self'"],
        connectSrc: getConnectSrcOrigins(),
        objectSrc: ["'none'"],
        baseUri: ["'self'"],
        formAction: getFormActionOrigins(),
        frameAncestors: ["'none'"],
        upgradeInsecureRequests: isProductionEnv(),
      }
    },
  })
}

/**
 * HSTS is only emitted for a request known to be HTTPS. The Node adapter sees a
 * plaintext socket behind a TLS-terminating reverse proxy, so a deployment that
 * declares trusted proxy hops may instead rely on the proxy's X-Forwarded-Proto.
 * A direct caller cannot profit: HSTS received over plain HTTP is ignored by
 * browsers, and `context.url.protocol` is never rewritten here.
 */
function isHttpsRequest(context: any): boolean {
  if (context.url.protocol === 'https:') return true
  let hops = Number.parseInt(process.env.MMS_TRUSTED_PROXY_HOPS ?? '0', 10)
  if (!Number.isFinite(hops) || hops <= 0) return false
  let forwarded = context.request.headers.get('x-forwarded-proto')
  if (!forwarded) return false
  let parts = forwarded
    .split(',')
    .map((value: string) => value.trim().toLowerCase())
    .filter(Boolean)
  if (parts.length < hops) return false
  let trustedIndex = parts.length - hops
  return parts[trustedIndex] === 'https'
}

export function securityHeaders() {
  return async (context: any, next: () => Promise<Response>) => {
    let response = await next()
    let headers = new Headers(response.headers)
    headers.set('X-Content-Type-Options', 'nosniff')
    headers.set('Referrer-Policy', 'strict-origin-when-cross-origin')
    headers.set('X-Frame-Options', 'DENY')
    if (isHttpsRequest(context)) {
      headers.set('Strict-Transport-Security', 'max-age=31536000; includeSubDomains')
    }
    return new Response(response.body, { status: response.status, statusText: response.statusText, headers })
  }
}
