// The `worker` login role for outbox jobs, Entra deprovisioning and malware
// scanning. URL policy lives here; pool mechanics live in ../db/role-pool.ts.
import { createRolePool, resolveRoleDatabaseUrl } from '../db/role-pool.ts'

const worker = createRolePool(
  () =>
    resolveRoleDatabaseUrl({
      role: 'worker',
      envVars: ['WORKER_DATABASE_URL', 'MMS_WORKER_DATABASE_URL'],
      missingProdMessage: 'WORKER_DATABASE_URL (or MMS_WORKER_DATABASE_URL) is required in production',
      missingBaseMessage:
        'DATABASE_URL or WORKER_DATABASE_URL is required. See docs/testing/native-environment.md',
    }),
  (() => {
    let raw = Number(process.env.MMS_WORKER_POOL_MAX)
    return Number.isFinite(raw) && raw >= 3 ? Math.floor(raw) : 12
  })(),
)

export function getWorkerPool() {
  return worker.get()
}

export async function closeWorkerPool(): Promise<void> {
  await worker.close()
}
