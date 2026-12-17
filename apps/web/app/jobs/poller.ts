import {
  defaultAlerter,
  type AlertSeverity,
  type AlertType,
} from '../audit_trail/alerter.ts'
import { alertBreakGlassActivated, sweepExpiredBreakGlass } from './break-glass-alerts.ts'
import { buildAbsoluteUrl, createMailTransport } from './mail-transport.ts'
import { buildSurveyScopeAttachment, sanitizeSingleLine } from './survey-scope-attachment.ts'
import { runEntraDeprovisionSync } from './entra-sync.ts'
import { scanQuarantinedDocumentVersion } from './malware-scanner.ts'
import { createScheduler } from './scheduler.ts'
import { getWorkerPool } from './worker-client.ts'
import { logError, log } from '../logger.ts'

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

type OutboxJobHandler = (
  job: OutboxJob,
  signal: AbortSignal,
) => Promise<void>

const outboxJobHandlers: Record<string, OutboxJobHandler> = {
  invite_email: async (job, signal) => {
    let transport = createMailTransport()
    let email = String(job.payload.email ?? '')
    let token = String(job.payload.token ?? '')
    let invitePath = `/invite/${token}`
    let inviteUrl = buildAbsoluteUrl(invitePath)
    await transport.send(
      {
        to: email,
        subject: 'Invitation to MMS',
        text: `You have been invited to the Maritime Management System (MMS).\n\nAccept your invitation: ${inviteUrl}`,
        payload: {
          ...job.payload,
          inviteUrl: invitePath,
        },
      },
      signal,
    )
  },
  company_membership_notice: async (job, signal) => {
    let transport = createMailTransport()
    let email = String(job.payload.email ?? '')
    let orgName = String(job.payload.org_name ?? 'a company')
    await transport.send(
      {
        to: email,
        subject: `MMS company access granted: ${orgName}`,
        text: `Your MMS account has been granted access to ${orgName}.`,
        payload: job.payload,
      },
      signal,
    )
  },
  password_reset_email: async (job, signal) => {
    let transport = createMailTransport()
    let email = String(job.payload.email ?? '')
    let token = String(job.payload.token ?? '')
    let resetPath = `/reset-password/${token}`
    let resetUrl = buildAbsoluteUrl(resetPath)
    await transport.send(
      {
        to: email,
        subject: 'Reset your MMS password',
        text: `A password reset was requested for your MMS account.\n\nReset your password: ${resetUrl}`,
        payload: {
          ...job.payload,
          resetUrl: resetPath,
        },
      },
      signal,
    )
  },
  survey_request_updated_email: async (job, signal) => {
    let transport = createMailTransport()
    let singleRecipient = sanitizeSingleLine(job.payload.recipient).toLowerCase()
    let rawEmails = singleRecipient
      ? [singleRecipient]
      : Array.isArray(job.payload.additional_emails)
        ? job.payload.additional_emails
        : []
    let recipients = [
      ...new Set(
        rawEmails
          .map((e) => sanitizeSingleLine(e).toLowerCase())
          .filter((e) => e.length > 0),
      ),
    ]
    if (recipients.length === 0) return

    let requestNo = sanitizeSingleLine(job.payload.request_no) || 'Survey Request'
    let subject = `MMS Survey Request Updated: ${requestNo}`
    for (let recipient of recipients) {
      await transport.send(
        {
          to: recipient,
          subject,
          text: `Survey request ${requestNo} has been updated in MMS.`,
          payload: job.payload,
        },
        signal,
      )
    }
  },
  survey_request_submitted_email: async (job, signal) => {
    let transport = createMailTransport()
    // Primary path: one outbox job per recipient (isolates delivery retries per address).
    // Fallback: legacy multi-recipient `additional_emails` array for any pre-migration rows.
    let singleRecipient = sanitizeSingleLine(job.payload.recipient).toLowerCase()
    let rawEmails = singleRecipient
      ? [singleRecipient]
      : Array.isArray(job.payload.additional_emails)
        ? job.payload.additional_emails
        : []
    let recipients = [
      ...new Set(
        rawEmails
          .map((e) => sanitizeSingleLine(e).toLowerCase())
          .filter((e) => e.length > 0),
      ),
    ]
    if (recipients.length === 0) return

    let requestNo = sanitizeSingleLine(job.payload.request_no) || 'Survey Request'
    let requestKind = sanitizeSingleLine(job.payload.request_kind) === 'doc' ? 'doc' : 'ship'
    let isResubmission = job.payload.is_resubmission === true
    let shipName = sanitizeSingleLine(job.payload.ship_name)
    let orgName = sanitizeSingleLine(job.payload.org_name)
    let targetLabel =
      requestKind === 'doc' ? orgName || 'Company DOC Audit' : shipName || 'Vessel Survey'
    let statusVerb = isResubmission ? 'Resubmitted' : 'Submitted'
    let attachment = buildSurveyScopeAttachment(job.payload)

    for (let email of recipients) {
      await transport.send(
        {
          to: email,
          subject: `Survey Request ${requestNo} ${statusVerb} — ${targetLabel}`,
          text: `Survey Request ${requestNo} (${targetLabel}) has been ${statusVerb.toLowerCase()}. See attached scope summary.`,
          payload: {
            ...job.payload,
            recipient: email,
          },
          attachments: [attachment],
        },
        signal,
      )
    }
  },
  entra_deprovision_sync: async () => {
    await runEntraDeprovisionSync()
  },
  qual_expiry_reminder: async (job, signal) => {
    let transport = createMailTransport()
    // C-6: Prefer single-recipient per-row payload from DB fan-out; keep legacy
    // `recipients[]` fallback for any rows enqueued before migration 59.
    let singleRecipient =
      typeof job.payload.recipient === 'string'
        ? sanitizeSingleLine(job.payload.recipient).toLowerCase()
        : ''
    let rawRecipients = singleRecipient
      ? [singleRecipient]
      : Array.isArray(job.payload.recipients)
        ? job.payload.recipients
        : []
    let recipients = [
      ...new Set(
        rawRecipients
          .map((e) => sanitizeSingleLine(e).toLowerCase())
          .filter((e) => e.length > 0),
      ),
    ]
    if (recipients.length === 0) return
    let totalItems = Number(job.payload.total_items ?? 0)
    let withinDays = Number(job.payload.within_days ?? 60)
    let subject = `MMS RO Code Qualification & Monitoring Reminder (${totalItems} item${totalItems === 1 ? '' : 's'} within ${withinDays}d)`
    for (let email of recipients) {
      await transport.send(
        {
          to: email,
          subject,
          text: `RO Code Qualification & Monitoring Reminder: ${totalItems} item(s) due within ${withinDays} days. Please review in MMS.`,
          payload: {
            ...job.payload,
            recipient: email,
            idempotency_key: `qual-expiry:${job.id}:${email}`,
          },
        },
        signal,
      )
    }
  },
  malware_scan: async (job, signal) => {
    let versionId = String(job.payload.versionId ?? '')
    if (!versionId) {
      throw new Error('unknown_outbox_kind: malware_scan missing versionId')
    }
    let scanOutcome = await scanQuarantinedDocumentVersion(versionId, { signal })
    if (scanOutcome.status === 'error') {
      let reason = scanOutcome.error ?? 'scanner_error'
      let isPermanentScanError =
        /^(document_version_not_found|quarantine_blob_not_found|unscanned_file_outside_quarantine|quarantine_digest_mismatch)/.test(
          reason,
        )
      throw new Error(
        `${isPermanentScanError ? 'malware_scan_fatal_error' : 'malware_scan_transient_error'}: ${reason}`,
      )
    }
  },
  break_glass_alert: async (job) => {
    await alertBreakGlassActivated(
      String(job.payload.user_id ?? ''),
      job.payload.valid_until == null ? null : String(job.payload.valid_until),
      job.payload.reason == null ? null : String(job.payload.reason),
      { direct: true },
    )
  },
  security_alert: async (job) => {
    let rawAlertType = String(job.payload.alert_type ?? '')
    let alertTypes: readonly AlertType[] = [
      'RECONCILIATION_DISCREPANCY',
      'SEAL_LAG_EXCEEDED',
      'FORWARDER_LAG_EXCEEDED',
      'FORWARDER_DELIVERY_FAILURE',
      'WORM_COLLISION_OR_CORRUPTION',
      'SEAL_TAMPER_DETECTED',
      'RETENTION_PURGE_EXECUTED',
      'CRYPTO_SHRED_EXECUTED',
      'MALWARE_DETECTED',
      'MALWARE_SCANNER_FAILURE',
      'ZERO_RECORD_ANOMALY',
      'BREAK_GLASS_ACTIVATED',
      'BREAK_GLASS_DRILL_OVERDUE',
      'ENTRA_SYNC_FAILURE',
    ]
    if (!alertTypes.includes(rawAlertType as AlertType)) {
      throw new Error(`unknown_security_alert_type: ${rawAlertType}`)
    }
    let rawSeverity = String(job.payload.severity ?? 'WARNING')
    let severity: AlertSeverity =
      rawSeverity === 'CRITICAL' || rawSeverity === 'INFO' ? rawSeverity : 'WARNING'
    let source = String(job.payload.source ?? 'outbox')
    let message = String(job.payload.message ?? '')
    let details = (job.payload.details as Record<string, unknown>) ?? {}
    await defaultAlerter.emitDirect(rawAlertType as AlertType, severity, source, message, details)
  },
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
    logError('expired_break_glass_sweep_failed', err)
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

  // Renew leases periodically in a single batched query with an overlap guard
  // so a slow early job cannot starve the worker pool or let leases expire.
  let heartbeatIntervalMs = Math.max(1000, Math.floor((leaseSeconds * 1000) / 2))
  let heartbeatInFlight = false
  let activeJobId: string | null = null
  let activeJobAbort: AbortController | null = null

  let heartbeatTimer = setInterval(() => {
    if (heartbeatInFlight || pendingLeases.size === 0) return
    heartbeatInFlight = true
    let ids = [...pendingLeases.keys()]
    let owner = workerId ?? jobs[0]?.leased_by ?? null
    void (async () => {
      try {
        if (!owner) return
        let res = await pool.query<{ job_id: string }>(
          'select job_id from private.job_heartbeat_batch($1::uuid[], $2, $3)',
          [ids, leaseSeconds, owner],
        )
        let renewed = new Set(res.rows.map((r) => r.job_id))
        for (let id of ids) {
          if (!renewed.has(id)) {
            lostLeases.add(id)
            pendingLeases.delete(id)
            if (activeJobId === id && activeJobAbort && !activeJobAbort.signal.aborted) {
              activeJobAbort.abort(new Error(`job_lease_lost: ${id}`))
            }
          }
        }
      } catch (err) {
        logError('outbox_batch_heartbeat_failed', err)
      } finally {
        heartbeatInFlight = false
      }
    })()
  }, heartbeatIntervalMs)
  heartbeatTimer.unref()

  let processedCount = 0
  try {
    for (let job of jobs) {
      if (lostLeases.has(job.id)) {
        pendingLeases.delete(job.id)
        log('warn', 'outbox_job_skipped_lease_lost', { jobId: job.id, jobKind: job.kind })
        continue
      }
      let leaseOwner = workerId ?? job.leased_by ?? null
      activeJobId = job.id
      activeJobAbort = new AbortController()
      try {
        let currentJob = job
        let handler = outboxJobHandlers[currentJob.kind]
        if (!handler) {
          throw new Error(`unknown_outbox_kind: ${currentJob.kind}`)
        }
        await handler(currentJob, activeJobAbort.signal)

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
            let isFatal =
              /(unknown_outbox_kind|malware_scan_fatal_error|Production email transport is not configured|INSTREAM size limit exceeded|clamd response exceeded|ClamAV response exceeded maximum length)/i.test(msg)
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
          logError('outbox_job_completion_failed', secondaryError, { jobId: job.id, jobKind: job.kind })
        }
      } finally {
        activeJobId = null
        activeJobAbort = null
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
  onError: (error) => logError('outbox_poller_error', error),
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

export function drainOutboxPoller(timeoutMs = 15_000): Promise<boolean> {
  return outboxScheduler.drain(timeoutMs)
}
