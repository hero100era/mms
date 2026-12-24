import { PgrstClient } from '@mms/pgrst-client'
import { createContextKey, type RequestContext } from 'remix/router'

import { AuthKey, isBreakGlassAuth, type SessionAuth } from '../auth/context.ts'
import { breakGlassClaims } from '../auth/service.ts'
import { signAccessToken } from '../auth/token-signer.ts'
import { isProductionEnv } from '../env.ts'
import { ClientIpKey, RequestIdKey, TraceparentKey } from './request-context.ts'

export let PgrstKey = createContextKey<PgrstClient>()

export function resolvePgrstBaseUrl(): string {
  let url = process.env.MMS_PGRST_URL
  if (url) return url
  if (isProductionEnv()) {
    throw new Error('MMS_PGRST_URL must be set in production')
  }
  return 'http://127.0.0.1:3001'
}

export function createAnonPgrstClient(
  context: Pick<RequestContext<any, any>, 'get'>,
): PgrstClient {
  return new PgrstClient({
    baseUrl: resolvePgrstBaseUrl(),
    requestId: context.get(RequestIdKey) as string | undefined,
    traceparent: context.get(TraceparentKey) as string | undefined,
    clientIp: context.get(ClientIpKey) as string | undefined,
  })
}

export function pgrst() {
  return async (
    context: RequestContext<any, any> & { session?: { id: string } },
    next: () => Promise<Response>,
  ) => {
    let auth = context.get(AuthKey) as SessionAuth | null
    let isPreMfaExternal =
      auth?.kind === 'external' && auth.authMethod === 'pwd' && !auth.mfaVerifiedAt
    if (auth && !isPreMfaExternal) {
      // H-10: a break-glass session carries `src` and the end of its window, so the
      // audit trail attributes every act to the activation and PostgREST can name the
      // moment access ends even before the assignment row is revoked.
      let window = isBreakGlassAuth(auth) ? await breakGlassClaims(auth.userId) : null
      if (isBreakGlassAuth(auth) && !window) {
        return next()
      }
      let base = {
        userId: auth.userId,
        role: auth.activeRole,
        sessionId: context.session?.id ?? '',
        authMethod: auth.authMethod,
      }
      let { token } = window
        ? signAccessToken({ ...base, source: window.src, breakGlassUntil: window.bg })
        : signAccessToken(base)
      context.set(
        PgrstKey,
        new PgrstClient({
          baseUrl: resolvePgrstBaseUrl(),
          token,
          requestId: context.get(RequestIdKey) as string | undefined,
          traceparent: context.get(TraceparentKey) as string | undefined,
          clientIp: context.get(ClientIpKey) as string | undefined,
        }),
      )
    }
    return next()
  }
}
