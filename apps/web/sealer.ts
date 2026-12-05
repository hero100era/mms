// Card H-11: the sealing deployment. Separate from both the web tier and the worker,
// connecting as `audit_sealer` and nothing else.
//
// Tier-2 sealing exists so that the audit trail is copied to WORM storage by something
// that does not share administration with the application. Production runs this as its
// own process (`npm run start:sealer`). In development `MMS_RUNTIME_ROLE=all` raises the
// same schedulers inside `server.ts`, so `npm run dev` actually exercises sealing.

import { closeSealerPool } from './app/audit_trail/sealer-client.ts'
import { drainSealSchedulers, primeSealSchedulers } from './app/audit_trail/seal-scheduler.ts'
import { assertPlan, runtimePlan } from './app/jobs/runtime.ts'
import { assertDevAuthAllowed } from './app/auth/dev-stub.ts'
import { log, logError } from './app/logger.ts'

assertDevAuthAllowed()

const plan = runtimePlan()
assertPlan(plan)
if (!plan.sealer) {
  throw new Error(
    `MMS_RUNTIME_ROLE=${plan.role} does not seal; this entrypoint is for the sealer deployment`,
  )
}

await primeSealSchedulers()

let shuttingDown = false
async function shutdown(signal: string) {
  if (shuttingDown) return
  shuttingDown = true
  try {
    log('info', 'sealer_stopping', { signal })
    let drainedCleanly = await drainSealSchedulers(15_000)
    await closeSealerPool().catch(() => {})
    if (!drainedCleanly) {
      logError('sealer_drain_timeout', new Error('In-flight runs remain active'))
      process.exit(1)
    }
    process.exit(0)
  } catch (err) {
    logError('sealer_shutdown_failed', err)
    process.exit(1)
  }
}

process.on('SIGINT', () => void shutdown('SIGINT'))
process.on('SIGTERM', () => void shutdown('SIGTERM'))
