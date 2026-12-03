import { drainBreakGlassDrillScheduler, startBreakGlassDrillScheduler } from './break-glass-alerts.ts'
import { drainEntraSyncScheduler, startEntraSyncScheduler } from './entra-sync.ts'
import { drainMalwareScanScheduler, startMalwareScanScheduler } from './malware-scanner.ts'
import { drainOutboxPoller, startOutboxPoller } from './poller.ts'
import { drainQuarantineSweepScheduler, startQuarantineSweepScheduler } from './quarantine-sweep.ts'

export function startBackgroundJobs(pollerOptions?: { keepAlive?: boolean; workerId?: string }): void {
  startOutboxPoller(undefined, pollerOptions)
  startEntraSyncScheduler()
  startMalwareScanScheduler()
  startQuarantineSweepScheduler()
  startBreakGlassDrillScheduler()
}

export function drainBackgroundJobs(timeoutMs: number): Promise<PromiseSettledResult<void>[]> {
  return Promise.allSettled([
    drainBreakGlassDrillScheduler(timeoutMs),
    drainQuarantineSweepScheduler(timeoutMs),
    drainMalwareScanScheduler(timeoutMs),
    drainEntraSyncScheduler(timeoutMs),
    drainOutboxPoller(timeoutMs),
  ])
}
