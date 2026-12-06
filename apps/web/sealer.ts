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
import { registerGracefulShutdown } from './app/jobs/process-runner.ts'

assertDevAuthAllowed()

const plan = runtimePlan()
assertPlan(plan)
if (!plan.sealer) {
  throw new Error(
    `MMS_RUNTIME_ROLE=${plan.role} does not seal; this entrypoint is for the sealer deployment`,
  )
}

await primeSealSchedulers()

registerGracefulShutdown({
  name: 'sealer',
  drain: drainSealSchedulers,
  cleanup: closeSealerPool,
})
