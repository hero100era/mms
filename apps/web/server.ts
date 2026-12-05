import * as http from 'node:http'
import { createRequestListener } from 'remix/node-fetch-server'

import { assertDevAuthAllowed } from './app/auth/dev-stub.ts'
import { drainBackgroundJobs, startBackgroundJobs } from './app/jobs/lifecycle.ts'
import { assertPlan, runtimePlan } from './app/jobs/runtime.ts'
import { closeGatewayPool } from './app/auth/gateway-client.ts'
import { closeWorkerPool } from './app/jobs/worker-client.ts'
import { closeSealerPool } from './app/audit_trail/sealer-client.ts'
import { drainSealSchedulers, primeSealSchedulers } from './app/audit_trail/seal-scheduler.ts'
import { setPeerAddress } from './app/middleware/request-context.ts'
import { router } from './app/router.ts'
import { log, logError } from './app/logger.ts'

assertDevAuthAllowed()

// Card H-11: the web tier serves HTTP. The job and sealer deployments are separate
// processes (see apps/web/worker.ts and apps/web/sealer.ts) so the web tier does not
// hold their database roles; in development the single process still does everything.
const plan = runtimePlan()
assertPlan(plan)
if (!plan.http) {
  throw new Error(
    `MMS_RUNTIME_ROLE=${plan.role} does not serve HTTP; start worker.ts or sealer.ts instead`,
  )
}

const port = process.env.PORT ? Number.parseInt(process.env.PORT, 10) : 44100
const hmrProxyPort = process.env.HMR_PROXY_PORT
  ? Number.parseInt(process.env.HMR_PROXY_PORT, 10)
  : null
const isHmr = process.env.REMIX_NODE_HMR === '1'

// A two-argument fetch handler makes the Node adapter pass the real peer address.
// `router.fetch` alone is a one-argument handler, so the address was previously
// discarded and every direct caller collapsed to the 0.0.0.0 throttle bucket.
const requestListener = createRequestListener(
  (request: Request, client: { address: string }) => {
    setPeerAddress(request, client.address)
    return router.fetch(request)
  },
  { trustProxy: isHmr },
)

const server = http.createServer(requestListener)

const allowDevLoopback =
  process.env.MMS_AUTH_STUB === '1' ||
  process.env.ALLOW_DEV_LOGIN === 'true' ||
  process.env.ALLOW_DEV_LOGIN === '1' ||
  isHmr
const host = process.env.HOST ?? (allowDevLoopback ? '127.0.0.1' : '0.0.0.0')

server.listen(port, host, () => {
  if (isHmr) {
    import('remix/node-hmr/runtime').then((nodeHmr) => nodeHmr.emitServerReady())
  }

  // `MMS_RUNTIME_ROLE=all` is a real plan, not a label: development must exercise
  // sealing, or the runbook's claim that `all` seals is false and the first seal in
  // production is the first seal anyone has seen.
  if (plan.sealer) {
    void primeSealSchedulers().catch((err) => logError('sealer_startup_failed', err))
  }

  if (plan.jobs) {
    startBackgroundJobs()
  }
  log('info', 'server_listening', { url: `http://localhost:${hmrProxyPort ?? port}` })
})

let shuttingDown = false

async function shutdown() {
  if (shuttingDown) {
    return
  }

  shuttingDown = true

  let forceTimer = setTimeout(() => {
    server.closeAllConnections()
    process.exit(1)
  }, 10_000)
  forceTimer.unref()

  let httpClosed = new Promise<void>((resolve) => {
    server.close(() => resolve())
    server.closeIdleConnections()
  })

  await Promise.allSettled([
    httpClosed,
    ...(plan.sealer ? [drainSealSchedulers(8_000)] : []),
    ...(plan.jobs ? [drainBackgroundJobs(8_000)] : []),
  ])

  await Promise.allSettled([closeWorkerPool(), closeGatewayPool(), closeSealerPool()])
  clearTimeout(forceTimer)
  process.exit(0)
}

process.on('SIGINT', shutdown)
process.on('SIGTERM', shutdown)
