// The sealing runtime: one place that owns the seal / reconcile / verify schedulers.
//
// `sealer.ts` is the dedicated deployment and starts this. `server.ts` also starts it
// when the runtime plan says the process seals (`MMS_RUNTIME_ROLE=all` in development),
// because a role that claims `sealer: true` and then seals nothing is a lie the
// deployment topology runbook would repeat.
import { checkSealBacklog, sealHorizon } from './sealer.ts'
import { reconcileAuditEvents } from './reconciler.ts'
import { verifyAuditSeals } from './verifier.ts'
import { defaultAlerter, OutboxAlertSink } from './alerter.ts'
import { getSealerPool } from './sealer-client.ts'
import { pruneSealedAudit, STATUTORY_RETENTION_CLASSES } from './retention.ts'
import { createScheduler, type Scheduler } from '../jobs/scheduler.ts'

function parseIntervalMs(raw: string | undefined, fallbackSeconds: number, minSeconds = 10): number {
  let parsed = Number.parseInt(raw ?? String(fallbackSeconds), 10)
  if (!Number.isFinite(parsed) || parsed < minSeconds) {
    return fallbackSeconds * 1000
  }
  return parsed * 1000
}

let schedulers: Scheduler[] | undefined
let sinkInstalled = false

async function runSealOnce(trigger: string): Promise<void> {
  let startedAt = Date.now()
  try {
    let result = await sealHorizon({ alerter: defaultAlerter })
    if (!result.sealed) {
      console.log(`Sealer ${trigger}: nothing to seal (${result.reason ?? 'empty horizon'})`)
    } else {
      console.log(
        `Sealer ${trigger}: sealed ${result.fromXid}..${result.toXid} ` +
          `(${result.changeLogCount} changes, ${result.eventCount} events) in ` +
          `${Date.now() - startedAt}ms -> ${result.wormUri}`,
      )
    }
    if (result.lagWarning) console.error(`Sealer lag warning: ${result.lagWarning}`)
  } catch (error) {
    // A failed seal must not kill the process: the horizon is unchanged, and the next
    // tick retries it. It must be loud, though, because an unsealed horizon is exactly
    // what the control is there to bound.
    console.error('Sealer run failed:', error)
  }
}

/** Starts sealing, reconciliation and verification. Idempotent. */
export function startSealSchedulers(): void {
  if (schedulers) return
  if (!sinkInstalled) {
    defaultAlerter.addSink(new OutboxAlertSink(getSealerPool()))
    sinkInstalled = true
  }

  // Sealing is idempotent per horizon, so a missed tick is recovered by the next one.
  let sealScheduler = createScheduler({
    label: 'sealer',
    intervalMs: parseIntervalMs(process.env.MMS_SEAL_INTERVAL_SECONDS, 900),
    run: () => runSealOnce('scheduled'),
    keepAlive: true,
  })

  let reconcileScheduler = createScheduler({
    label: 'audit reconciliation',
    intervalMs: parseIntervalMs(process.env.MMS_RECONCILE_INTERVAL_SECONDS, 3600),
    run: async () => {
      try {
        let report = await reconcileAuditEvents({ alerter: defaultAlerter })
        if (report.status === 'discrepancies_found') {
          console.error(`Reconciliation detected ${report.discrepancyCount} discrepancy(ies)`)
        }
      } catch (err) {
        console.error('Audit reconciliation run failed:', err)
      }
    },
    keepAlive: true,
  })

  let verifyScheduler = createScheduler({
    label: 'audit verification',
    intervalMs: parseIntervalMs(process.env.MMS_VERIFY_INTERVAL_SECONDS, 21600),
    run: async () => {
      try {
        // Zero-record seals and an advancing unsealed backlog are the two cheapest
        // signals that sealing has silently stopped; both are alerts, not log lines.
        let report = await verifyAuditSeals({ alerter: defaultAlerter, alertOnZeroRecords: true })
        if (report.status !== 'PASS') {
          console.error(`Audit verification detected ${report.errors.length} tamper/gap error(s)`)
        }
        let backlog = await checkSealBacklog(getSealerPool())
        if (backlog.hasWarning && backlog.warningMessage) {
          console.error(backlog.warningMessage)
          await defaultAlerter.emit(
            'SEAL_LAG_EXCEEDED',
            'WARNING',
            'AuditVerifier',
            backlog.warningMessage,
            { backlog: backlog.backlog.toString(), sealedXid: backlog.sealedXid },
          )
        }
      } catch (err) {
        console.error('Audit verification run failed:', err)
      }
    },
    keepAlive: true,
  })

  // Active-database retention is a destructive compliance control, so it runs only
  // when an operator has said so. The deadline it enforces is visible in
  // audit_trail.retention_purge_run, and the purge itself refuses unverified seals.
  let retentionScheduler: Scheduler | undefined
  if (process.env.MMS_RETENTION_PRUNE_ENABLED === '1') {
    retentionScheduler = createScheduler({
      label: 'audit retention purge',
      intervalMs: parseIntervalMs(process.env.MMS_RETENTION_INTERVAL_SECONDS, 86_400),
      keepAlive: true,
      run: async () => {
        let now = new Date()
        for (let code of Object.keys(STATUTORY_RETENTION_CLASSES)) {
          let def = STATUTORY_RETENTION_CLASSES[code]!
          if (def.activeDbRetentionYears === null) continue
          // Only records older than the active-DB window are eligible.
          let cutoff = new Date(now)
          cutoff.setUTCFullYear(cutoff.getUTCFullYear() - def.activeDbRetentionYears)
          try {
            let result = await pruneSealedAudit({
              pool: getSealerPool(),
              retentionClass: code,
              olderThan: cutoff,
              reason: `Scheduled active-DB retention purge for ${code}`,
              alerter: defaultAlerter,
            })
            if (result.changeLogsPurged > 0 || result.eventsPurged > 0) {
              console.log(
                `Retention ${code}: purged ${result.changeLogsPurged} change_log and ` +
                  `${result.eventsPurged} event rows sealed before ${cutoff.toISOString()}`,
              )
            }
          } catch (err) {
            // A refused purge (unverified seal, window not reached) is expected; log it
            // and keep the other classes moving.
            console.error(`Retention ${code} skipped:`, err instanceof Error ? err.message : err)
          }
        }
      },
    })
  }

  schedulers = [verifyScheduler, reconcileScheduler, sealScheduler, ...(retentionScheduler ? [retentionScheduler] : [])]
  for (let scheduler of schedulers) {
    scheduler.start()
  }
}

/**
 * Runs the first seal synchronously, then installs the timers. A restart therefore
 * never leaves a horizon waiting for a full interval.
 */
export async function primeSealSchedulers(): Promise<void> {
  startSealSchedulers()
  await runSealOnce('startup')
}

/** Stops future ticks and waits for in-flight runs. */
export async function drainSealSchedulers(timeoutMs = 15_000): Promise<boolean> {
  if (!schedulers) return true
  let results = await Promise.allSettled(schedulers.map((scheduler) => scheduler.drain(timeoutMs)))
  schedulers = undefined
  return results.every((r) => r.status === 'fulfilled' && r.value !== false)
}
