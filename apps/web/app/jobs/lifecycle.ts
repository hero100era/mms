import { drainBreakGlassDrillScheduler, startBreakGlassDrillScheduler } from './break-glass-alerts.ts'
import { drainEcertOrphanReconcileScheduler, startEcertOrphanReconcileScheduler } from './ecert-orphan-reconcile.ts'
import { drainEntraSyncScheduler, startEntraSyncScheduler } from './entra-sync.ts'
import { drainMalwareScanScheduler, startMalwareScanScheduler } from './malware-scanner.ts'
import { drainOutboxPoller, startOutboxPoller } from './poller.ts'
import { drainQuarantineSweepScheduler, startQuarantineSweepScheduler } from './quarantine-sweep.ts'

export function startBackgroundJobs(pollerOptions?: { keepAlive?: boolean; workerId?: string }): void {
  startOutboxPoller(undefined, pollerOptions)
  startEntraSyncScheduler()
  startMalwareScanScheduler()
  startQuarantineSweepScheduler()
  startEcertOrphanReconcileScheduler()
  startBreakGlassDrillScheduler()
}

export async function drainBackgroundJobs(timeoutMs: number): Promise<boolean> {
  let results = await Promise.allSettled([
    drainBreakGlassDrillScheduler(timeoutMs),
    drainEcertOrphanReconcileScheduler(timeoutMs),
    drainQuarantineSweepScheduler(timeoutMs),
    drainMalwareScanScheduler(timeoutMs),
    drainEntraSyncScheduler(timeoutMs),
    drainOutboxPoller(timeoutMs),
  ])
  return results.every((r) => r.status === 'fulfilled' && r.value !== false)
}
