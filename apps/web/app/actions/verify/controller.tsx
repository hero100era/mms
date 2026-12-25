import { createController } from 'remix/router'
import { redirect } from 'remix/response/redirect'

import { createAnonPgrstClient } from '../../middleware/pgrst.ts'
import { ClientIpKey } from '../../middleware/request-context.ts'
import { routes } from '../../routes.ts'
import { render } from '../context.ts'
import { VerifyCertificatePage, type PublicVerifyResult } from './pages/verify.tsx'

// CE-6: Per-IP token-bucket rate limiter for public /verify lookups (30 req/min).
const VERIFY_RATE_LIMIT = 30
const VERIFY_WINDOW_MS = 60_000
const VERIFY_MAX_BUCKETS = 10_000
const verifyBuckets = new Map<string, { tokens: number; updatedAt: number }>()

export function consumeVerifyToken(clientIp: string, now = Date.now()): boolean {
  let key = clientIp || 'unknown'
  let bucket = verifyBuckets.get(key)
  if (!bucket) {
    if (verifyBuckets.size >= VERIFY_MAX_BUCKETS) {
      let oldestKey = verifyBuckets.keys().next().value
      if (oldestKey !== undefined) verifyBuckets.delete(oldestKey)
    }
    bucket = { tokens: VERIFY_RATE_LIMIT, updatedAt: now }
    verifyBuckets.set(key, bucket)
  } else {
    let elapsed = Math.max(0, now - bucket.updatedAt)
    let refill = (elapsed / VERIFY_WINDOW_MS) * VERIFY_RATE_LIMIT
    bucket.tokens = Math.min(VERIFY_RATE_LIMIT, bucket.tokens + refill)
    bucket.updatedAt = now
  }
  if (bucket.tokens < 1) return false
  bucket.tokens -= 1
  return true
}

export default createController(routes.verify, {
  actions: {
    async index(context) {
      let url = new URL(context.request.url)
      let utn = url.searchParams.get('utn')?.trim().toUpperCase() || ''
      let imo = url.searchParams.get('imo')?.trim() || ''

      if (utn) {
        let qs = imo ? `?imo=${encodeURIComponent(imo)}` : ''
        return redirect(`${routes.verify.lookup.href({ utn })}${qs}`)
      }

      return render(
        context,
        <VerifyCertificatePage utnQuery="" imoQuery="" result={null} />,
      )
    },

    async lookup(context) {
      let clientIp = String(context.get(ClientIpKey) ?? '')
      if (!consumeVerifyToken(clientIp)) {
        return new Response('Too many verification requests. Please try again in a minute.', {
          status: 429,
          headers: {
            'Content-Type': 'text/plain; charset=utf-8',
            'Retry-After': '60',
            'Cache-Control': 'no-store',
          },
        })
      }

      let utn = String(context.params.utn ?? '').trim().toUpperCase()
      let url = new URL(context.request.url)
      let imo = url.searchParams.get('imo')?.trim() || ''

      if (!utn) {
        return redirect(routes.verify.index.href())
      }

      let result: PublicVerifyResult | null = null
      let error: string | null = null
      try {
        let client = createAnonPgrstClient(context)
        result = await client.rpc('certificate_verify_public', {
          p_utn: utn,
          p_imo_number: imo || null,
        })
      } catch {
        error = 'Unable to verify certificate right now. Please try again shortly.'
      }

      return render(
        context,
        <VerifyCertificatePage
          utnQuery={utn}
          imoQuery={imo}
          result={result}
          error={error}
        />,
      )
    },
  },
})
