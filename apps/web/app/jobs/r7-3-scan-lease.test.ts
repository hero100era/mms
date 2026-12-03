import assert from 'node:assert/strict'
import { test, describe, before, after } from 'remix/test'
import * as crypto from 'node:crypto'
import { Pool } from 'pg'

if (!process.env.DATABASE_URL) {
  process.env.DATABASE_URL = 'postgresql://postgres@localhost:55432/mms_dev?host=/tmp'
}

import { withRole } from '../db/role-pool.ts'
import { closeWorkerPool } from './worker-client.ts'
import {
  releaseClaim,
  scanQuarantinedDocumentVersion,
} from './malware-scanner.ts'
import { MockMalwareScannerClient, setMalwareScanner } from '../storage/scanner.ts'
import { getStorage, putQuarantineFile } from '../storage/service.ts'

/**
 * ADR-0023 §8 scan claim/lease state machine.
 *
 * The lease lives in the database (`private.claim_quarantine_scan`,
 * `private.release_quarantine_scan_claim`, lease enforcement inside
 * `private.document_version_record_scan`); these tests verify the TypeScript
 * worker honours it: claim before scanning, `scan_claim_unavailable` on a live
 * lease, reclaim after expiry, and `releaseClaim` on pre-scan failures.
 */
function stripPassword(url: string): string {
  try {
    let parsed = new URL(url)
    parsed.password = ''
    return parsed.toString()
  } catch {
    return url
  }
}

async function removeQuiet(storage: ReturnType<typeof getStorage>, path: string): Promise<void> {
  try {
    await storage.remove(path)
  } catch {
    // best-effort cleanup
  }
}

describe('ADR-0023 §8: scan claim lease (TS worker side)', () => {
  // Owner connection for fixture writes the worker role cannot perform.
  let admin: Pool

  // A dedicated survey request from the seed fixtures, and the seeded global
  // int_sysadmin whose scope covers any office unit.
  const entityId = '00000000-0000-4000-8000-000000000201'
  const SYSADMIN_USER = '00000000-0000-4000-8000-000000000113'

  before(async () => {
    // Fixture writes run through the migrator login (which can `set role
    // mms_owner`); the worker role cannot write core tables directly.
    let ownerUrl = process.env.MIGRATOR_DATABASE_URL || withRole(stripPassword(process.env.DATABASE_URL!), 'migrator')
    admin = new Pool({ connectionString: ownerUrl, max: 1 })
    cap = new Pool({ connectionString: withRole(stripPassword(process.env.DATABASE_URL!), 'authenticator'), max: 1 })
    setMalwareScanner(new MockMalwareScannerClient())
  })

  // Rows created by these tests (quarantine versions + their document) would
  // otherwise linger as committed 'pending' scan-queue entries that pollute
  // list_pending_quarantine_scans for later suites.
  let createdDocIds: string[] = []
  let createdUploadIds: string[] = []

  async function purgeCreatedDocs(): Promise<void> {
    if (createdUploadIds.length > 0) {
      let c = await admin.connect()
      try {
        await c.query('begin')
        await c.query('set local role mms_owner')
        await c.query('delete from core.upload where id = any($1::uuid[])', [createdUploadIds])
        await c.query('commit')
      } catch {
        await c.query('rollback').catch(() => {})
      } finally {
        c.release()
      }
      createdUploadIds = []
    }
    for (let docId of createdDocIds) {
      let c = await admin.connect()
      try {
        await c.query('begin')
        await c.query('set local role mms_owner')
        await c.query('delete from core.document_version where document_id = $1', [docId])
        await c.query('delete from core.document where id = $1', [docId])
        await c.query('commit')
      } catch {
        await c.query('rollback').catch(() => {})
      } finally {
        c.release()
      }
    }
    createdDocIds = []
  }

  let cap: Pool

  after(async () => {
    await purgeCreatedDocs()
    await closeWorkerPool()
    await cap.end()
    await admin.end()
  })

  /**
   * Creates a quarantined document version the way the finalize action does
   * (api.document_create_version, which starts it in `pending`), then puts the
   * bytes it points at into storage.
   */
  async function createQuarantinedVersion(
    fileName: string,
    content: Buffer,
  ): Promise<{ versionId: string; path: string; sha256Hex: string }> {
    let sha256Hex = crypto.createHash('sha256').update(content).digest('hex')
    let uploadId = crypto.randomUUID()
    let path = `quarantine/${uploadId}/${fileName}`
    await putQuarantineFile(path, content, fileName)

    let uc = await admin.connect()
    try {
      await uc.query('begin')
      await uc.query('set local role mms_owner')
      await uc.query(
        `insert into core.upload (
           id, entity_type, entity_id, doc_type, file_name, mime_type,
           byte_size, sha256, quarantine_path, upload_state, expires_at, finalize_lease_expires_at, created_by
         ) values (
           $1, 'survey_request', $2, 'specification', $3, 'application/pdf',
           $4, $5, $6, 'finalizing', now() + interval '1 hour', now() + interval '15 minutes', $7
         )`,
        [uploadId, entityId, fileName, content.length, Buffer.from(sha256Hex, 'hex'), path, SYSADMIN_USER],
      )
      await uc.query('commit')
      createdUploadIds.push(uploadId)
    } catch (err) {
      await uc.query('rollback').catch(() => {})
      throw err
    } finally {
      uc.release()
    }

    // api USAGE and document_create_version EXECUTE are capability-role
    // privileges: walk the same authenticator → int_sysadmin path PostgREST
    // uses, inside one transaction so the claims GUC and the role switch share
    // a scope (SET LOCAL ROLE also resets other GUCs set before it).
    let versionId: string
    let client = await cap.connect()
    try {
      await client.query('begin')
      await client.query('set local role int_sysadmin')
      await client.query("select set_config('request.jwt.claims', $1, true)", [
        JSON.stringify({ sub: SYSADMIN_USER, role: 'int_sysadmin' }),
      ])
      let res = await client.query<{ document_create_version: string }>(
        `select api.document_create_version(
           'survey_request', $1, 'specification', 'Lease test', $2, 'application/pdf', $3, $4, $5, $6
         ) as document_create_version`,
        [entityId, fileName, content.length, `\\x${sha256Hex}`, path, uploadId],
      )
      versionId = res.rows[0].document_create_version

      // Track the document for cleanup; every version of this test lands on
      // one doc. int_sysadmin holds core USAGE (bootstrap grants), and the
      // read must precede COMMIT because SET LOCAL role ends with it.
      let docRes = await client.query<{ document_id: string }>(
        'select document_id from core.document_version where id = $1',
        [versionId],
      )
      createdDocIds.push(docRes.rows[0].document_id)
      await client.query('commit')
    } catch (err) {
      await client.query('rollback').catch(() => {})
      throw err
    } finally {
      client.release()
    }
    return { versionId, path, sha256Hex }
  }



  async function getVersionState(
    versionId: string,
  ): Promise<{ scan_status: string; scan_attempts: number; lease_live: boolean }> {
    // The migrator login is noinherit: every statement that touches core tables
    // must SET LOCAL ROLE mms_owner first, inside its own transaction.
    let client = await admin.connect()
    try {
      await client.query('begin')
      await client.query('set local role mms_owner')
      let res = await client.query<{
        scan_status: string
        scan_attempts: number
        lease_live: boolean
      }>(
        `select scan_status, scan_attempts,
                scan_lease_expires_at is not null and scan_lease_expires_at > clock_timestamp() as lease_live
           from core.document_version where id = $1`,
        [versionId],
      )
      await client.query('commit')
      return res.rows[0]
    } finally {
      client.release()
    }
  }


  // A separate pool logged in as the worker login role: the same connection
  // identity the scanner itself uses, for claim/release fixture actions that
  // mms_owner cannot execute (worker-only EXECUTE grants).
  let workerAdmin: Pool
  before(async () => {
    workerAdmin = new Pool({
      connectionString: withRole(stripPassword(process.env.DATABASE_URL!), 'worker'),
      max: 1,
    })
  })
  after(async () => {
    await workerAdmin.end()
  })

  async function claimAsWorker(versionId: string): Promise<number | null> {
    let res = await workerAdmin.query<{ claim_quarantine_scan: number | null }>(
      'select private.claim_quarantine_scan($1)',
      [versionId],
    )
    return res.rows[0].claim_quarantine_scan
  }

  async function releaseAsWorker(
    versionId: string,
    reason: string,
    expectedAttempts: number,
  ): Promise<void> {
    await workerAdmin.query('select private.release_quarantine_scan_claim($1, $2, $3)', [
      versionId,
      reason,
      expectedAttempts,
    ])
  }

  test('claim → scan → verdict records a clean verdict and clears the lease', async () => {
    let content = Buffer.from('lease flow happy path')
    let { versionId, path } = await createQuarantinedVersion('lease-happy.pdf', content)

    let outcome = await scanQuarantinedDocumentVersion(versionId)
    assert.equal(outcome.status, 'clean')
    assert.ok(outcome.promotedPath, 'clean verdict promotes the blob')

    let state = await getVersionState(versionId)
    assert.equal(state.scan_status, 'clean')
    assert.equal(state.lease_live, false, 'verdict clears the lease')
    assert.equal(state.scan_attempts, 1, 'exactly one claim was taken')

    let storage = getStorage()
    await removeQuiet(storage, outcome.promotedPath!)
    await removeQuiet(storage, path)
  })

  test('a live lease blocks a second claim: scan_claim_unavailable', async () => {
    let content = Buffer.from('lease conflict case')
    let { versionId, path } = await createQuarantinedVersion('lease-conflict.pdf', content)

    // Someone else holds the claim: the row is 'scanning' with a live lease.
    assert.equal(await claimAsWorker(versionId), 1, 'fixture claim succeeds')

    // The worker-side scan must refuse to double-scan.
    let outcome = await scanQuarantinedDocumentVersion(versionId)
    assert.equal(outcome.status, 'error')
    assert.equal(outcome.error, 'scan_claim_unavailable')

    // The holder can still finish the scan normally.
    let state = await getVersionState(versionId)
    assert.equal(state.scan_status, 'scanning', 'refused worker left the claim intact')

    await releaseAsWorker(versionId, 'test cleanup', 1)
    let storage = getStorage()
    await removeQuiet(storage, path)
  })

  test('an expired lease is reclaimable by the next scan attempt', async () => {
    let content = Buffer.from('lease expiry case')
    let { versionId, path } = await createQuarantinedVersion('lease-expiry.pdf', content)

    // Take a claim, then age the lease out (simulating a crashed worker).
    await claimAsWorker(versionId)
    let uc = await admin.connect()
    try {
      await uc.query('begin')
      await uc.query('set local role mms_owner')
      await uc.query(
        "update core.document_version set scan_lease_expires_at = clock_timestamp() - interval '1 minute' where id = $1",
        [versionId],
      )
      await uc.query('commit')
    } finally {
      uc.release()
    }

    // The next scan reclaims the expired lease and completes.
    let outcome = await scanQuarantinedDocumentVersion(versionId)
    assert.equal(outcome.status, 'clean', 'expired lease does not block a fresh scan')

    let state = await getVersionState(versionId)
    assert.equal(state.scan_status, 'clean')
    assert.equal(state.lease_live, false)
    assert.equal(state.scan_attempts, 2, 'reclaim increments the attempt counter')

    let storage = getStorage()
    await removeQuiet(storage, outcome.promotedPath!)
    await removeQuiet(storage, path)
  })

  test('releaseClaim returns a failed pre-scan to the pending queue', async () => {
    let content = Buffer.from('release claim case')
    let { versionId, path } = await createQuarantinedVersion('lease-release.pdf', content)

    // Take a claim like Phase 1 of a scan would.
    let expectedAttempts = await claimAsWorker(versionId)
    assert.equal(expectedAttempts, 1, 'initial claim increments attempt counter')

    // Pre-scan failure: release the claim, the version must be scannable again.
    await releaseClaim(versionId, 'storage read failed: test', expectedAttempts)

    let state = await getVersionState(versionId)
    assert.equal(state.scan_status, 'pending', 'released claim returns to pending')
    assert.equal(state.lease_live, false)

    // A release on a non-scanning row is a no-op, not an error.
    await releaseClaim(versionId, 'no claim held', expectedAttempts)
    let after = await getVersionState(versionId)
    assert.equal(after.scan_status, 'pending')

    let storage = getStorage()
    await removeQuiet(storage, path)
  })
})
