import { defaultAlerter } from '../audit_trail/alerter.ts'
import { alertBreakGlassActivated, sweepExpiredBreakGlass } from './break-glass-alerts.ts'
import { devMailbox } from './dev-mailbox.ts'
import { runEntraDeprovisionSync } from './entra-sync.ts'
import { scanQuarantinedDocumentVersion } from './malware-scanner.ts'
import { createScheduler } from './scheduler.ts'
import { getWorkerPool } from './worker-client.ts'

export type OutboxJob = {
  id: string
  kind: string
  payload: Record<string, unknown>
  attempts: number
  enqueued_by: string | null
}

export interface PollOptions {
  limit?: number
  leaseSeconds?: number
  workerId?: string
  retryTransient?: boolean
  defaultRetryDelaySeconds?: number
}

export async function heartbeatJob(
  jobId: string,
  extendSeconds = 60,
  workerId: string | null = null,
): Promise<void> {
  await getWorkerPool().query('select private.job_heartbeat($1, $2, $3)', [jobId, extendSeconds, workerId])
}

export async function pollOnce(options?: PollOptions): Promise<number> {
  let pool = getWorkerPool()
  let limit = options?.limit ?? 10
  let leaseSeconds = options?.leaseSeconds ?? 60
  let workerId = options?.workerId ?? null
  let retryTransient = options?.retryTransient ?? true
  let retryDelay = options?.defaultRetryDelaySeconds ?? null

  // R8.5: Asynchronous cleanup of expired break-glass accounts
  await sweepExpiredBreakGlass().catch((err) => {
    console.error('Failed to sweep expired break-glass accounts:', err)
    return 0
  })

  let claimRes = await pool.query<OutboxJob & { leased_by: string | null }>(
    'select id, kind, payload, attempts, enqueued_by, leased_by from private.job_claim($1, $2, $3)',
    [limit, leaseSeconds, workerId],
  )
  let jobs = claimRes.rows
  if (jobs.length === 0) return 0

  let pendingLeases = new Map<string, string | null>()
  let lostLeases = new Set<string>()
  for (let job of jobs) {
    pendingLeases.set(job.id, workerId ?? job.leased_by ?? null)
  }

  // Renew leases periodically across all claimed jobs still queued or running
  // in this batch so a slow early job cannot let later jobs' leases expire.
  let heartbeatIntervalMs = Math.max(1000, Math.floor((leaseSeconds * 1000) / 2))
  let heartbeatTimer = setInterval(() => {
    for (let [id, owner] of pendingLeases) {
      void heartbeatJob(id, leaseSeconds, owner).catch((err) => {
        let msg = err instanceof Error ? err.message : String(err)
        if (msg.includes('job_not_processing')) {
          lostLeases.add(id)
          pendingLeases.delete(id)
        }
        console.error(`Failed to heartbeat outbox job ${id}:`, err)
      })
    }
  }, heartbeatIntervalMs)
  heartbeatTimer.unref()

  let processedCount = 0
  try {
    for (let job of jobs) {
      if (lostLeases.has(job.id)) {
        pendingLeases.delete(job.id)
        console.warn(`Skipping outbox job ${job.id} (${job.kind}): lease lost before execution`)
        continue
      }
      let leaseOwner = workerId ?? job.leased_by ?? null
      try {
        let currentJob = job

        if (currentJob.kind === 'invite_email') {
          if (process.env.NODE_ENV === 'production') {
            throw new Error('Production email transport is not configured; refusing to send invite_email to devMailbox')
          }
          let email = String(currentJob.payload.email ?? '')
          let token = String(currentJob.payload.token ?? '')
          devMailbox.send({
            to: email,
            subject: 'Invitation to MMS',
            payload: {
              ...currentJob.payload,
              inviteUrl: `/invite/${token}`,
            },
          })
        } else if (currentJob.kind === 'password_reset_email') {
          if (process.env.NODE_ENV === 'production') {
            throw new Error('Production email transport is not configured; refusing to send password_reset_email to devMailbox')
          }
          let email = String(currentJob.payload.email ?? '')
          let token = String(currentJob.payload.token ?? '')
          devMailbox.send({
            to: email,
            subject: 'Reset your MMS password',
            payload: {
              ...currentJob.payload,
              resetUrl: `/reset-password/${token}`,
            },
          })
        } else if (currentJob.kind === 'entra_deprovision_sync') {
          await runEntraDeprovisionSync()
        } else if (currentJob.kind === 'malware_scan') {
          let versionId = String(currentJob.payload.versionId ?? '')
          if (!versionId) {
            throw new Error('unknown_outbox_kind: malware_scan missing versionId')
          }
          let scanOutcome = await scanQuarantinedDocumentVersion(versionId)
          if (scanOutcome.status === 'error') {
            throw new Error(`malware_scan_transient_error: ${scanOutcome.error ?? 'scanner_error'}`)
          }
        } else if (currentJob.kind === 'break_glass_alert') {
          // R1.6: activation writes two outbox rows transactionally (IT security
          // and HO Compliance). Until this branch existed they were claimed and
          // silently marked done without ever leaving the process.
          await alertBreakGlassActivated(
            String(currentJob.payload.user_id ?? ''),
            currentJob.payload.valid_until == null ? null : String(currentJob.payload.valid_until),
            currentJob.payload.reason == null ? null : String(currentJob.payload.reason),
            { direct: true },
          )
        } else if (currentJob.kind === 'security_alert') {
          // R8.5: Security-critical event alert delivery with durable retries & dead-letter queue
          let alertType = String(currentJob.payload.alert_type ?? '')
          let severity = (currentJob.payload.severity ?? 'WARNING') as any
          let source = String(currentJob.payload.source ?? 'outbox')
          let message = String(currentJob.payload.message ?? '')
          let details = (currentJob.payload.details as Record<string, unknown>) ?? {}
          await defaultAlerter.emitDirect(alertType as any, severity, source, message, details)
        } else {
          // An unrecognised kind must not be acknowledged. Marking it `failed`
          // makes the gap visible in the outbox instead of losing the work.
          throw new Error(`unknown_outbox_kind: ${currentJob.kind}`)
        }

        await pool.query('select private.job_complete($1, $2, $3, $4, $5, $6)', [
          job.id,
          'done',
          null,
          null,
          null,
          leaseOwner,
        ])
        processedCount++
      } catch (error) {
        try {
          let msg = error instanceof Error ? error.message : 'Unknown error'
          if (retryTransient) {
            let isFatal = /unknown_outbox_kind/.test(msg)
            let status = isFatal ? 'dead_letter' : 'retry'
            let errorClass = isFatal ? 'fatal' : 'transient'
            await pool.query('select private.job_complete($1, $2, $3, $4, $5, $6)', [
              job.id,
              status,
              msg,
              errorClass,
              retryDelay,
              leaseOwner,
            ])
          } else {
            await pool.query('select private.job_complete($1, $2, $3, $4, $5, $6)', [
              job.id,
              'failed',
              msg,
              'unhandled',
              null,
              leaseOwner,
            ])
          }
          processedCount++
        } catch (secondaryError) {
          console.error('Failed to complete job as failed:', secondaryError)
        }
      } finally {
        pendingLeases.delete(job.id)
      }
    }
  } finally {
    clearInterval(heartbeatTimer)
  }
  return processedCount
}

let activeWorkerId: string | undefined

const outboxScheduler = createScheduler({
  label: 'outbox poller',
  intervalMs: 5000,
  run: () => pollOnce({ retryTransient: true, workerId: activeWorkerId }),
  onError: (error) => console.error('outbox poller error:', error),
})

export function startOutboxPoller(
  intervalMs = 5000,
  options?: { keepAlive?: boolean; workerId?: string },
): void {
  if (options?.workerId) {
    activeWorkerId = options.workerId
  }
  outboxScheduler.start(intervalMs, options)
}

export function drainOutboxPoller(timeoutMs = 15_000): Promise<void> {
  return outboxScheduler.drain(timeoutMs)
}
