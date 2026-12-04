// Card H-11: the job deployment. No HTTP listener, no request path, and only the
// `worker` database role (see app/jobs/worker-client.ts). Run it with
// `MMS_RUNTIME_ROLE=worker npm run start:worker`.
//
// It runs the outbox poller, the outbox-driven side effects it knows how to dispatch,
// the Entra deprovisioning sync and the malware scanner. Splitting this out of the web
// process is what lets the web tier hold no `worker` credential at all.

import crypto from 'node:crypto'
import os from 'node:os'
import { drainBackgroundJobs, startBackgroundJobs } from './app/jobs/lifecycle.ts'
import { assertPlan, runtimePlan } from './app/jobs/runtime.ts'
import { defaultAlerter, OutboxAlertSink } from './app/audit_trail/alerter.ts'
import { closeWorkerPool, getWorkerPool } from './app/jobs/worker-client.ts'
import { assertDevAuthAllowed } from './app/auth/dev-stub.ts'

assertDevAuthAllowed()

const plan = runtimePlan()
assertPlan(plan)
if (!plan.jobs) {
  throw new Error(
    `MMS_RUNTIME_ROLE=${plan.role} does not run application jobs; this entrypoint is for the worker`,
  )
}

const workerInstanceId = `worker-${os.hostname()}-${process.pid}-${crypto.randomUUID().slice(0, 8)}`
defaultAlerter.addSink(new OutboxAlertSink(getWorkerPool()))
startBackgroundJobs({ keepAlive: true, workerId: workerInstanceId })
console.log(`Worker started (runtime role ${plan.role})`)

let shuttingDown = false

async function shutdown(signal: string) {
  if (shuttingDown) return
  shuttingDown = true
  try {
    console.log(`Worker stopping on ${signal}; draining in-flight jobs...`)
    let drainedCleanly = await drainBackgroundJobs(15_000)
    await closeWorkerPool().catch(() => {})
    if (!drainedCleanly) {
      console.error('Worker drain timed out with in-flight jobs still active; exiting non-zero')
      process.exit(1)
    }
    process.exit(0)
  } catch (err) {
    console.error('Worker shutdown failed:', err)
    process.exit(1)
  }
}

process.on('SIGINT', () => void shutdown('SIGINT'))
process.on('SIGTERM', () => void shutdown('SIGTERM'))
