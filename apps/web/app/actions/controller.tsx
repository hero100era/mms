import { createController } from 'remix/router'
import { routes } from '../routes.ts'
import { publicJwks } from '../auth/token-signer.ts'
import { checkReadiness } from '../health.ts'

export default createController(routes, {
  actions: {
    health() {
      // Liveness: the process is up and routing. Dependencies are reported by /readyz.
      return Response.json(
        { status: 'ok' },
        { headers: { 'Cache-Control': 'no-store' } },
      )
    },

    async ready() {
      let report = await checkReadiness()
      return Response.json(report, {
        status: report.status === 'ready' ? 200 : 503,
        headers: { 'Cache-Control': 'no-store' },
      })
    },

    jwks() {
      let body = JSON.stringify(publicJwks())
      return new Response(body, {
        status: 200,
        headers: {
          'Content-Type': 'application/json',
          'Cache-Control': 'public, max-age=60',
        },
      })
    },
  },
})
