import { isProductionEnv } from '../env.ts'
import type { Pool } from 'pg'
import { defaultAlerter } from '../audit_trail/alerter.ts'
import {
  getEntraDirectoryClient,
  hasCustomEntraDirectoryClient,
  type EntraDirectoryClient,
} from '../auth/entra-client.ts'
import { withClient } from '../db/role-pool.ts'
import { createScheduler } from './scheduler.ts'
import { getWorkerPool } from './worker-client.ts'
import { log, logError } from '../logger.ts'

export interface EntraSyncOptions {
  client?: EntraDirectoryClient
  pool?: Pool
  reason?: string
  /** Opt into Microsoft Graph /users/delta pass (also enabled via MMS_ENTRA_USE_DELTA=1). */
  useDelta?: boolean
  /** Explicit tenant UUID for Graph Delta sync (falls back to MMS_ENTRA_TENANT_ID). */
  tenantId?: string
  /** Auto-apply intra-unit line_manager_id changes without staging a transfer_drift proposal. */
  autoSyncIntraUnitManager?: boolean
}

export interface EntraSyncResult {
  runId: string | number
  status: 'clean' | 'deprovisioned' | 'failed'
  usersChecked: number
  usersDeprovisioned: number
  deprovisionedUserIds: string[]
  proposalsStaged: string[]
  driftProposalsStaged: string[]
  details: Record<string, unknown>
  errorMessage?: string
}

async function mapConcurrent<T, R>(items: T[], limit: number, fn: (item: T) => Promise<R>): Promise<R[]> {
  let results = new Array<R>(items.length)
  let index = 0
  async function worker() {
    while (index < items.length) {
      let i = index++
      results[i] = await fn(items[i]!)
    }
  }
  let workers = Array.from({ length: Math.min(limit, items.length) }, () => worker())
  await Promise.all(workers)
  return results
}

/**
 * Executes a full Entra deprovisioning synchronization pass against MMS staff users.
 * Continues scanning remaining users even if individual user checks fail, ensuring
 * that the 24-hour Revocation SLA is fulfilled for all eligible staff accounts.
 */
export async function runEntraDeprovisionSync(options?: EntraSyncOptions): Promise<EntraSyncResult> {
  let directoryClient = options?.client ?? getEntraDirectoryClient()
  let shouldUseDelta =
    Boolean(options?.useDelta || process.env.MMS_ENTRA_USE_DELTA === '1') &&
    typeof directoryClient.listUsersDelta === 'function'
  if (shouldUseDelta) {
    return runEntraDeltaSync(options)
  }
  let pool = options?.pool ?? getWorkerPool()

  let usersChecked = 0
  let deprovisionedUserIds: string[] = []
  let deprovisionDetails: Record<string, unknown> = {}
  let proposalsStaged: string[] = []
  let driftProposalsStaged: string[] = []
  let userErrors: Record<string, string> = {}
  let recorded = false

  try {
    // 1. Fetch active and suspended internal staff users
    let staffRes = await pool.query<{
      user_id: string
      entra_tenant_id: string
      entra_object_id: string
      display_name: string
      email: string
      status: string
      has_position: boolean
      current_job_title_code: string | null
      current_unit_code: string | null
      current_line_manager_entra_oid: string | null
    }>('select user_id, entra_tenant_id, entra_object_id, display_name, email, status, has_position, current_job_title_code, current_unit_code, current_line_manager_entra_oid from private.entra_sync_list_staff()')

    let staffUsers = staffRes.rows
    usersChecked = staffUsers.length

    // Bounded concurrency directory checks (default concurrency = 5)
    let userStatuses = await mapConcurrent(staffUsers, 5, async (user) => {
      try {
        let status = await directoryClient.getUserStatus(user.entra_tenant_id, user.entra_object_id)
        return { user, status }
      } catch (dirErr) {
        let msg = dirErr instanceof Error ? dirErr.message : String(dirErr)
        logError('entra_directory_check_failed', dirErr, { userId: user.user_id })
        return { user, error: msg }
      }
    })

    for (let item of userStatuses) {
      let { user, status, error: dirErr } = item
      if (dirErr) {
        userErrors[user.user_id] = dirErr
        continue
      }
      if (!status) continue

      let shouldDeprovision = false
      let deprovisionReason = ''

      if (!status.exists || status.deleted) {
        shouldDeprovision = true
        deprovisionReason = 'Entra deprovisioning sync: Account deleted in Microsoft Entra'
      } else if (!status.accountEnabled) {
        shouldDeprovision = true
        deprovisionReason = 'Entra deprovisioning sync: Account disabled in Microsoft Entra'
      } else if (!status.hasMmsUserRole) {
        shouldDeprovision = true
        deprovisionReason = 'Entra deprovisioning sync: MMS.User app role removed in Microsoft Entra'
      }

      if (shouldDeprovision) {
        let details = {
          entraTenantId: user.entra_tenant_id,
          entraObjectId: user.entra_object_id,
          directoryStatus: status,
        }

        try {
          let depRes = await pool.query<{ deprovision_staff_user: { deactivated: boolean } }>(
            'select private.deprovision_staff_user($1, $2, $3) as deprovision_staff_user',
            [user.user_id, deprovisionReason, JSON.stringify(details)],
          )

          let result = depRes.rows[0]?.deprovision_staff_user
          if (result?.deactivated) {
            deprovisionedUserIds.push(user.user_id)
            deprovisionDetails[user.user_id] = {
              reason: deprovisionReason,
              status,
            }
          }
        } catch (depErr) {
          let msg = depErr instanceof Error ? depErr.message : String(depErr)
          logError('entra_deprovision_db_failed', depErr, { userId: user.user_id })
          userErrors[user.user_id] = msg
        }

        // A deprovisioned account must not be proposed for a position in the same pass.
        continue
      }

      // Card H-13 + ADR-0035: stage either an initial position proposal (no active position)
      // or a transfer_drift proposal when an active staff member's Entra office, title, or
      // reporting manager diverges from their active iam.staff_position. Sync stages proposals
      // only — HR always decides.
      let norm = (v?: string | null) => (v ?? '').trim().toLowerCase()
      let driftFields: string[] = []
      if (user.has_position) {
        if (status.officeLocation && norm(status.officeLocation) !== norm(user.current_unit_code)) {
          driftFields.push('officeLocation')
        }
        if (status.jobTitle && norm(status.jobTitle) !== norm(user.current_job_title_code)) {
          driftFields.push('jobTitle')
        }
        if (
          status.managerObjectId &&
          norm(status.managerObjectId) !== norm(user.current_line_manager_entra_oid)
        ) {
          driftFields.push('manager')
        }
      }

      let shouldStageInitial =
        !user.has_position && Boolean(status.jobTitle || status.officeLocation || status.managerObjectId)
      let shouldStageDrift = user.has_position && driftFields.length > 0

      if (shouldStageInitial || shouldStageDrift) {
        let proposalKind = shouldStageDrift ? 'transfer_drift' : 'initial'
        try {
          await pool.query(
            'select private.position_proposal_record($1, $2, $3, $4, $5, null, $6, $7) as proposal_id',
            [
              user.user_id,
              status.jobTitle ?? null,
              status.department ?? null,
              status.officeLocation ?? null,
              JSON.stringify({
                source: 'entra',
                proposalKind,
                ...(driftFields.length > 0 ? { driftFields } : {}),
                userPrincipalName: status.userPrincipalName ?? null,
                jobTitle: status.jobTitle ?? null,
                department: status.department ?? null,
                officeLocation: status.officeLocation ?? null,
                managerObjectId: status.managerObjectId ?? null,
                managerDisplayName: status.managerDisplayName ?? null,
              }),
              status.managerObjectId ?? null,
              proposalKind,
            ],
          )
          proposalsStaged.push(user.user_id)
          if (shouldStageDrift) {
            driftProposalsStaged.push(user.user_id)
          }
        } catch (proposalErr) {
          // A proposal failure is recorded against the user but must not stop the
          // deprovisioning pass: losing an account revocation to a staging problem
          // would be a worse outcome than a missing proposal.
          let msg = proposalErr instanceof Error ? proposalErr.message : String(proposalErr)
          logError('entra_position_proposal_failed', proposalErr, { userId: user.user_id })
          userErrors[user.user_id] = msg
        }
      }
    }

    let hasErrors = Object.keys(userErrors).length > 0
    let finalStatus: 'clean' | 'deprovisioned' | 'failed' = hasErrors
      ? 'failed'
      : deprovisionedUserIds.length > 0
        ? 'deprovisioned'
        : 'clean'

    let aggregateError = hasErrors
      ? Object.entries(userErrors)
          .map(([uid, msg]) => `user ${uid}: ${msg}`)
          .join('; ')
      : null

    let recordedDetails = {
      ...deprovisionDetails,
      ...(hasErrors ? { errors: userErrors } : {}),
      ...(proposalsStaged.length > 0 ? { proposalsStaged } : {}),
      ...(driftProposalsStaged.length > 0 ? { driftProposalsStaged } : {}),
    }

    // 2. Record synchronization run in audit_trail.entra_sync_run
    let recordRes = await pool.query<{ run_id: string | number }>(
      'select private.record_entra_sync_run($1, $2, $3, $4, $5, $6) as run_id',
      [
        finalStatus,
        usersChecked,
        deprovisionedUserIds.length,
        deprovisionedUserIds,
        aggregateError,
        JSON.stringify(recordedDetails),
      ],
    )
    let runId = recordRes.rows[0]?.run_id ?? 0
    recorded = true

    if (hasErrors) {
      throw new Error(`Entra deprovisioning sync encountered errors: ${aggregateError}`)
    }

    return {
      runId,
      status: finalStatus,
      usersChecked,
      usersDeprovisioned: deprovisionedUserIds.length,
      deprovisionedUserIds,
      proposalsStaged,
      driftProposalsStaged,
      details: deprovisionDetails,
    }
  } catch (error) {
    let errorMsg = error instanceof Error ? error.message : String(error)
    if (!recorded) {
      try {
        await pool.query<{ run_id: string | number }>(
          'select private.record_entra_sync_run($1, $2, $3, $4, $5, $6) as run_id',
          [
            'failed',
            usersChecked,
            deprovisionedUserIds.length,
            deprovisionedUserIds,
            errorMsg,
            JSON.stringify(deprovisionDetails),
          ],
        )
      } catch (recordErr) {
        logError('entra_sync_run_record_failed', recordErr)
      }
    }
    throw error
  }
}

/**
 * Checks if Entra synchronization is overdue and runs an immediate sync pass if needed.
 */


/**
 * High-scale Microsoft Graph /users/delta synchronization pass (designed for 8,000+ staff).
 *
 * 1. Resumes from persisted @odata.deltaLink cursor (auto-resetting on 410 Gone).
 * 2. Pre-seeds internal iam.app_user accounts for MMS.User assignees before first login
 *    so manager chains resolve immediately in /org-chart.
 * 3. Automatically deprovisions deleted/disabled/unassigned accounts (24h SLA).
 * 4. Applies low-risk profile metadata (display_name, email, and optionally intra-unit
 *    line_manager_id) while keeping authority-bearing unit/title changes HR-gated via
 *    iam.position_proposal (resolved through core.org_unit_alias).
 */
export async function runEntraDeltaSync(options?: EntraSyncOptions): Promise<EntraSyncResult> {
  let pool = options?.pool ?? getWorkerPool()
  let directoryClient = options?.client ?? getEntraDirectoryClient()
  if (typeof directoryClient.listUsersDelta !== 'function') {
    throw new Error('Configured EntraDirectoryClient does not support listUsersDelta')
  }

  let tenantId = (options?.tenantId ?? process.env.MMS_ENTRA_TENANT_ID ?? '').trim()
  if (!tenantId) {
    throw new Error('tenantId or MMS_ENTRA_TENANT_ID is required for Entra delta sync')
  }

  let autoSyncManager =
    options?.autoSyncIntraUnitManager ?? process.env.MMS_ENTRA_AUTO_SYNC_INTRA_UNIT_MANAGER === '1'

  let usersChecked = 0
  let deprovisionedUserIds: string[] = []
  let deprovisionDetails: Record<string, unknown> = {}
  let proposalsStaged: string[] = []
  let driftProposalsStaged: string[] = []
  let seededUserIds: string[] = []
  let metadataUpdatedIds: string[] = []
  let userErrors: Record<string, string> = {}
  let recorded = false

  try {
    let cursorRes = await pool.query<{ delta_link: string | null }>(
      `select private.entra_sync_cursor_get($1::uuid, 'users_delta') as delta_link`,
      [tenantId],
    )
    let cursor = cursorRes.rows[0]?.delta_link ?? null

    let delta = await directoryClient.listUsersDelta(tenantId, cursor)
    if (delta.deltaExpired) {
      log('warn', 'entra_delta_cursor_expired_resetting', { tenantId })
      delta = await directoryClient.listUsersDelta(tenantId, null)
    }

    // Load current staff index for fast O(1) lookup by Entra OID
    let staffRes = await pool.query<{
      user_id: string
      entra_tenant_id: string
      entra_object_id: string
      display_name: string
      email: string
      status: string
      has_position: boolean
      current_job_title_code: string | null
      current_unit_code: string | null
      current_line_manager_entra_oid: string | null
    }>('select user_id, entra_tenant_id, entra_object_id, display_name, email, status, has_position, current_job_title_code, current_unit_code, current_line_manager_entra_oid from private.entra_sync_list_staff()')

    let byOid = new Map(staffRes.rows.map((r) => [r.entra_object_id.toLowerCase(), r]))

    // Pass 1: Pre-seed active MMS.User accounts before proposal/manager resolution so managers exist first
    for (let rec of delta.users) {
      let oidKey = rec.objectId.toLowerCase()
      let isEligibleActive = !rec.deleted && rec.accountEnabled && rec.hasMmsUserRole !== false
      if (isEligibleActive && !byOid.has(oidKey)) {
        try {
          let seedRes = await pool.query<{ user_id: string }>(
            'select private.entra_sync_seed_staff($1::uuid, $2::uuid, $3, $4) as user_id',
            [tenantId, rec.objectId, rec.email ?? rec.userPrincipalName ?? null, rec.displayName ?? null],
          )
          let seededId = seedRes.rows[0]?.user_id
          if (seededId) {
            seededUserIds.push(seededId)
            byOid.set(oidKey, {
              user_id: seededId,
              entra_tenant_id: tenantId,
              entra_object_id: rec.objectId,
              display_name: rec.displayName ?? rec.email ?? rec.objectId,
              email: rec.email ?? rec.userPrincipalName ?? '',
              status: 'active',
              has_position: false,
              current_job_title_code: null,
              current_unit_code: null,
              current_line_manager_entra_oid: null,
            })
          }
        } catch (seedErr) {
          let msg = seedErr instanceof Error ? seedErr.message : String(seedErr)
          logError('entra_seed_staff_failed', seedErr, { objectId: rec.objectId })
          userErrors[rec.objectId] = msg
        }
      }
    }

    // Pass 2: Process deprovisioning, low-risk metadata updates, and authority-bearing proposals
    let norm = (v?: string | null) => (v ?? '').trim().toLowerCase()
    usersChecked = delta.users.length

    for (let rec of delta.users) {
      let user = byOid.get(rec.objectId.toLowerCase())
      if (!user) continue

      let shouldDeprovision = rec.deleted || !rec.accountEnabled || rec.hasMmsUserRole === false
      if (shouldDeprovision) {
        let deprovisionReason = rec.deleted
          ? 'Entra delta sync: Account deleted in Microsoft Entra'
          : !rec.accountEnabled
            ? 'Entra delta sync: Account disabled in Microsoft Entra'
            : 'Entra delta sync: MMS.User app role removed in Microsoft Entra'
        try {
          let depRes = await pool.query<{ deprovision_staff_user: { deactivated: boolean } }>(
            'select private.deprovision_staff_user($1, $2, $3) as deprovision_staff_user',
            [user.user_id, deprovisionReason, JSON.stringify({ tenantId, record: rec })],
          )
          if (depRes.rows[0]?.deprovision_staff_user?.deactivated) {
            deprovisionedUserIds.push(user.user_id)
            deprovisionDetails[user.user_id] = { reason: deprovisionReason }
          }
        } catch (depErr) {
          let msg = depErr instanceof Error ? depErr.message : String(depErr)
          logError('entra_delta_deprovision_failed', depErr, { userId: user.user_id })
          userErrors[user.user_id] = msg
        }
        continue
      }

      // Check authority-bearing drift (unit or jobTitle) vs reporting manager drift
      let unitInput = rec.orgUnitCode || rec.officeLocation || rec.department || null
      let authorityDriftFields: string[] = []
      let managerDrifted = false
      if (user.has_position) {
        if (unitInput && norm(unitInput) !== norm(user.current_unit_code)) {
          authorityDriftFields.push(rec.orgUnitCode ? 'orgUnitCode' : rec.officeLocation ? 'officeLocation' : 'department')
        }
        if (rec.jobTitle && norm(rec.jobTitle) !== norm(user.current_job_title_code)) {
          authorityDriftFields.push('jobTitle')
        }
        if (rec.managerObjectId && norm(rec.managerObjectId) !== norm(user.current_line_manager_entra_oid)) {
          managerDrifted = true
        }
      }

      // Low-risk metadata sync (display_name, email, and intra-unit manager if opted-in and no authority drift)
      let canAutoSyncMgr = autoSyncManager && user.has_position && authorityDriftFields.length === 0 && managerDrifted
      try {
        let metaRes = await pool.query<{ meta: { profile_updated: boolean; manager_updated: boolean } }>(
          'select private.entra_sync_apply_metadata($1::uuid, $2, $3, $4::uuid, $5) as meta',
          [
            user.user_id,
            rec.displayName ?? null,
            rec.email ?? rec.userPrincipalName ?? null,
            canAutoSyncMgr ? (rec.managerObjectId ?? null) : null,
            canAutoSyncMgr,
          ],
        )
        let meta = metaRes.rows[0]?.meta
        if (meta?.profile_updated || meta?.manager_updated) {
          metadataUpdatedIds.push(user.user_id)
        }
        if (meta?.manager_updated) {
          managerDrifted = false
        }
      } catch (metaErr) {
        let msg = metaErr instanceof Error ? metaErr.message : String(metaErr)
        logError('entra_delta_metadata_failed', metaErr, { userId: user.user_id })
        userErrors[user.user_id] = msg
      }

      let driftFields = [...authorityDriftFields, ...(managerDrifted ? ['manager'] : [])]
      let shouldStageInitial =
        !user.has_position && Boolean(rec.jobTitle || unitInput || rec.managerObjectId)
      let shouldStageDrift = user.has_position && driftFields.length > 0

      if (shouldStageInitial || shouldStageDrift) {
        let proposalKind = shouldStageDrift ? 'transfer_drift' : 'initial'
        try {
          await pool.query(
            'select private.position_proposal_record($1, $2, $3, $4, $5, null, $6, $7) as proposal_id',
            [
              user.user_id,
              rec.jobTitle ?? null,
              rec.department ?? null,
              rec.officeLocation ?? null,
              JSON.stringify({
                source: 'entra_delta',
                proposalKind,
                ...(driftFields.length > 0 ? { driftFields } : {}),
                userPrincipalName: rec.userPrincipalName ?? null,
                orgUnitCode: rec.orgUnitCode ?? null,
                jobTitle: rec.jobTitle ?? null,
                department: rec.department ?? null,
                officeLocation: rec.officeLocation ?? null,
                managerObjectId: rec.managerObjectId ?? null,
                managerDisplayName: rec.managerDisplayName ?? null,
              }),
              rec.managerObjectId ?? null,
              proposalKind,
            ],
          )
          proposalsStaged.push(user.user_id)
          if (shouldStageDrift) {
            driftProposalsStaged.push(user.user_id)
          }
        } catch (proposalErr) {
          let msg = proposalErr instanceof Error ? proposalErr.message : String(proposalErr)
          logError('entra_delta_proposal_failed', proposalErr, { userId: user.user_id })
          userErrors[user.user_id] = msg
        }
      }
    }

    let hasErrors = Object.keys(userErrors).length > 0
    let finalStatus: 'clean' | 'deprovisioned' | 'failed' = hasErrors
      ? 'failed'
      : deprovisionedUserIds.length > 0
        ? 'deprovisioned'
        : 'clean'

    let aggregateError = hasErrors
      ? Object.entries(userErrors)
          .map(([uid, msg]) => `user ${uid}: ${msg}`)
          .join('; ')
      : null

    let recordedDetails = {
      mode: 'delta',
      tenantId,
      ...deprovisionDetails,
      ...(hasErrors ? { errors: userErrors } : {}),
      ...(seededUserIds.length > 0 ? { seededUserIds } : {}),
      ...(metadataUpdatedIds.length > 0 ? { metadataUpdatedIds } : {}),
      ...(proposalsStaged.length > 0 ? { proposalsStaged } : {}),
      ...(driftProposalsStaged.length > 0 ? { driftProposalsStaged } : {}),
    }

    let recordRes = await pool.query<{ run_id: string | number }>(
      'select private.record_entra_sync_run($1, $2, $3, $4, $5, $6) as run_id',
      [
        finalStatus,
        usersChecked,
        deprovisionedUserIds.length,
        deprovisionedUserIds,
        aggregateError,
        JSON.stringify(recordedDetails),
      ],
    )
    let runId = recordRes.rows[0]?.run_id ?? 0
    recorded = true

    if (!hasErrors && delta.deltaLink) {
      await pool.query(
        `select private.entra_sync_cursor_set($1::uuid, 'users_delta', $2, $3::bigint)`,
        [tenantId, delta.deltaLink, runId],
      )
    }

    if (hasErrors) {
      throw new Error(`Entra delta sync encountered errors: ${aggregateError}`)
    }

    return {
      runId,
      status: finalStatus,
      usersChecked,
      usersDeprovisioned: deprovisionedUserIds.length,
      deprovisionedUserIds,
      proposalsStaged,
      driftProposalsStaged,
      details: recordedDetails,
    }
  } catch (error) {
    let errorMsg = error instanceof Error ? error.message : String(error)
    if (!recorded) {
      try {
        await pool.query<{ run_id: string | number }>(
          'select private.record_entra_sync_run($1, $2, $3, $4, $5, $6) as run_id',
          [
            'failed',
            usersChecked,
            deprovisionedUserIds.length,
            deprovisionedUserIds,
            errorMsg,
            JSON.stringify({ mode: 'delta', tenantId, ...deprovisionDetails }),
          ],
        )
      } catch (recordErr) {
        logError('entra_sync_run_record_failed', recordErr)
      }
    }
    throw error
  }
}

export async function checkAndRunOverdueEntraSync(intervalMs = 24 * 60 * 60 * 1000): Promise<void> {
  try {
    let isOverdue = false
    await withClient(getWorkerPool(), async (client) => {
      let res = await client.query<{ last_run_at: Date | null }>(`
        select max(run_at) as last_run_at
          from audit_trail.entra_sync_run
         where status in ('clean', 'deprovisioned')
      `)
      let lastRun = res.rows[0]?.last_run_at
      isOverdue = !lastRun || Date.now() - new Date(lastRun).getTime() >= intervalMs
    })
    if (isOverdue) {
      await runEntraDeprovisionSync()
    }
  } catch (err) {
    let msg = err instanceof Error ? err.message : String(err)
    logError('entra_sync_overdue_check_failed', err)
    await defaultAlerter
      .emit(
        'ENTRA_SYNC_FAILURE',
        'CRITICAL',
        'entra-sync-worker',
        `Overdue Entra deprovisioning sync check/run failed: ${msg}`,
        { error: msg, intervalMs },
      )
      .catch((alertErr) => {
        logError('entra_sync_failure_alert_failed', alertErr)
      })
  }
}

let entraIntervalMs = 24 * 60 * 60 * 1000

const entraSyncScheduler = createScheduler({
  label: 'entra deprovision sync',
  intervalMs: entraIntervalMs,
  run: runEntraDeprovisionSync,
  onStart: () => checkAndRunOverdueEntraSync(entraIntervalMs),
  onError: (error, phase) =>
    phase === 'startup'
      ? logError('entra_sync_initial_check_failed', error)
      : logError('entra_sync_scheduled_check_failed', error),
})

/**
 * Starts the periodic Entra deprovisioning sync scheduler (default: every 24 hours).
 * Runs an initial overdue check upon startup so server restarts do not delay sync.
 */
export function startEntraSyncScheduler(intervalMs = 24 * 60 * 60 * 1000): void {
  // Gracefully skip in dev/test if Entra credentials are not configured and no mock client set
  if (!process.env.MMS_ENTRA_CLIENT_SECRET && !hasCustomEntraDirectoryClient()) {
    if (isProductionEnv()) {
      if (process.env.MMS_ENTRA_CLIENT_ID || process.env.MMS_ENTRA_TENANT_ID) {
        throw new Error(
          'MMS_ENTRA_CLIENT_SECRET is required in production when Entra integration is configured',
        )
      }
      log('warn', 'entra_sync_scheduler_disabled', {
        reason: 'MMS_ENTRA_CLIENT_SECRET, MMS_ENTRA_CLIENT_ID, and MMS_ENTRA_TENANT_ID are all unset',
      })
    }
    return
  }
  entraIntervalMs = intervalMs
  entraSyncScheduler.start(intervalMs)
}

export function drainEntraSyncScheduler(timeoutMs = 15_000): Promise<boolean> {
  return entraSyncScheduler.drain(timeoutMs)
}
