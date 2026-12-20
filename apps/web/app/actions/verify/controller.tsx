import { PgrstClient } from '@mms/pgrst-client'
import { createController } from 'remix/router'
import { redirect } from 'remix/response/redirect'

import { isProductionEnv } from '../../env.ts'
import { ClientIpKey, RequestIdKey, TraceparentKey } from '../../middleware/request-context.ts'
import { routes } from '../../routes.ts'
import { render } from '../context.ts'
import { VerifyCertificatePage, type PublicVerifyResult } from './pages/verify.tsx'

function resolvePgrstBaseUrl(): string {
  let url = process.env.MMS_PGRST_URL
  if (url) return url
  if (isProductionEnv()) {
    throw new Error('MMS_PGRST_URL must be set in production')
  }
  return 'http://127.0.0.1:3001'
}

function createAnonPgrstClient(context: any): PgrstClient {
  return new PgrstClient({
    baseUrl: resolvePgrstBaseUrl(),
    requestId: context.get(RequestIdKey) as string | undefined,
    traceparent: context.get(TraceparentKey) as string | undefined,
    clientIp: context.get(ClientIpKey) as string | undefined,
  })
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
