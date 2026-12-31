import { spawn } from 'node:child_process'
import * as fs from 'node:fs'
import * as net from 'node:net'
import * as os from 'node:os'
import * as path from 'node:path'
import { Client } from 'pg'
import { runRemixTest } from 'remix/test/cli'
import {
  getPostgrestPidFile,
  listMigrationDirectories,
  parseDatabaseUrl,
  probePostgrest,
  psql,
  withDatabase,
} from '../db/scripts/lib.ts'
import {
  isAllowedHost,
  isDisposableDatabaseName,
  isSafeAppEnv,
} from '../db/scripts/testenv-safety.ts'
import { ensureAcceptanceKeys } from './lib/test-keys.ts'
import { startAcceptanceEnvironment } from './testenv-start.ts'
import { stopPostgrestDaemon } from './testenv-stop.ts'

process.env.NODE_ENV ??= 'test'
process.env.APP_ENV ??= 'test'
process.env.MMS_FAST_TEST_HASH ??= '1'
process.env.MMS_LOG_LEVEL ??= 'silent'

const webDir = path.resolve(import.meta.dirname, '..', 'apps', 'web')

/**
 * Suites verified to have no shared-table or global-state races:
 * - Pure unit tests (no PostgreSQL access)
 * - Integration tests using disjoint UUID prefixes, client IPs, and scratch DBs
 *
 * Any test file NOT listed in PARALLEL_SAFE_FILES or SERIAL_LANES automatically
 * runs in a final serial catch-all pass (`concurrency: 1`), so newly added
 * integration tests remain serialized by default.
 */
const UNIT_FILES = [
  // Pure unit tests (no DB)
  'app/actions/catalog-cache.test.ts',
  'app/auth/capabilities.test.ts',
  'app/lib/command.test.ts',
  'app/lib/load.test.ts',
  'app/lib/pagination.test.ts',
  'app/lib/format/format.test.ts',
  'app/lib/parse/parse.test.ts',
  'app/actions/context.test.ts',
  'app/actions/document-degraded.test.tsx',
  'app/actions/errors.test.ts',
  'app/actions/loaders.test.ts',
  'app/actions/ships/loaders.test.ts',
  'app/actions/jobs/report/components/sections/certificate-helpers.test.ts',
  'app/actions/verify/controller.test.ts',
  'app/certificates/certificate-pdf-http.test.ts',
  'app/actions/utils.test.ts',
  'app/actions/validation.test.ts',
  'app/audit_trail/canonical.test.ts',
  'app/audit_trail/worm-audit.test.ts',
  'app/audit_trail/worm-storage.test.ts',
  'app/auth/dev-stub.test.ts',
  'app/auth/entra.test.ts',
  'app/auth/google.test.ts',
  'app/auth/password.test.ts',
  'app/auth/token-signer.test.ts',
  'app/db/role-pool.test.ts',
  'app/env.test.ts',
  'app/csrf-exemption.test.ts',
  'app/health.test.ts',
  'app/logger.test.ts',
  'app/jobs/mail-transport.test.ts',
  'app/jobs/runtime.test.ts',
  'app/jobs/scheduler.test.ts',
  'app/jobs/survey-scope-attachment.test.ts',
  'app/middleware/public-paths.test.ts',
  'app/middleware/request-context.test.ts',
  'app/storage/azure-blob.test.ts',
  'app/storage/scanner.test.ts',
  'app/storage/sniff.test.ts',
]

// Ordered slowest-first (LPT scheduling) so long DB/HTTP suites start immediately
// and fast unit suites backfill the tail of Phase 1.
const DB_PARALLEL_FILES = [
  // Disjoint-entity DB/HTTP tests
  'app/actions/survey.test.ts',
  'app/actions/ships.test.ts',
  'app/actions/jobs.test.ts',
  'app/actions/org-management.test.ts',
  'app/actions/uploads.test.ts',
  'app/actions/admin-controls.test.ts',
  'app/actions/response-headers.test.ts',
  'app/actions/controller.test.ts',
  'app/actions/step-up.test.ts',
  'app/actions/separation-of-duties.test.ts',
  'app/actions/dev-login.test.ts',
  'app/actions/proposals.test.ts',
  'app/actions/body-limits.test.ts',
  'app/actions/workflow-concurrency.test.ts',
  'app/auth/session-storage.test.ts',
  'app/middleware/security-headers.test.ts',
  'app/actions/jwks.test.ts',
  'app/actions/health-route.test.ts',
  'app/middleware/require-break-glass.test.ts',
  'app/jobs/break-glass-alerts.test.ts',
  'app/actions/step-up-throttle.test.ts',
]

/**
 * Shared-state suites partitioned into disjoint resource domains.
 * Each lane runs strictly serially (`concurrency: 1`), while independent lanes
 * execute concurrently in Phase 2.
 */
const SERIAL_LANES: Record<string, string[]> = {
  outbox_and_worker: [
    'app/actions/reset-logout-sessions.test.ts',
    'app/jobs/poller.test.ts',
    'app/jobs/outbox-leasing.test.ts',
  ],
  malware_and_quarantine: [
    'app/actions/malware-scan.test.ts',
    'app/jobs/malware-quarantine.test.ts',
    'app/jobs/scan-lease.test.ts',
  ],
  auth_and_oauth: [
    'app/actions/oauth-callback.test.ts',
    'app/actions/oauth-entra.test.ts',
    'app/actions/oauth-google.test.ts',
  ],
}

/**
 * Audit-trail sealing & verification suites require a quiescent database
 * (no concurrent transactions advancing tx_id horizons mid-pagination).
 */
const QUIESCENT_AUDIT_FILES = [
  'app/jobs/entra-sync.test.ts',
  'app/audit_trail/retention.test.ts',
  'app/audit_trail/seal-readback.test.ts',
  'app/audit_trail/sealer.test.ts',
  'app/audit_trail/verifier.test.ts',
]

const PARALLEL_SAFE_FILES = [...DB_PARALLEL_FILES, ...UNIT_FILES]
const ALL_SERIAL_LANE_FILES = Object.values(SERIAL_LANES).flat()
const CATEGORIZED_FILES = new Set([
  ...PARALLEL_SAFE_FILES,
  ...ALL_SERIAL_LANE_FILES,
  ...QUIESCENT_AUDIT_FILES,
])

function findUncategorizedTestFiles(dir: string, relBase = ''): string[] {
  let found: string[] = []
  for (let entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (entry.name === 'node_modules') continue
    let rel = relBase ? `${relBase}/${entry.name}` : entry.name
    let full = path.join(dir, entry.name)
    if (entry.isDirectory()) {
      found.push(...findUncategorizedTestFiles(full, rel))
    } else if (/\.test(?:\.(?:e2e|browser))?\.tsx?$/.test(entry.name) && !CATEGORIZED_FILES.has(rel)) {
      found.push(rel)
    }
  }
  return found.sort()
}

function parseArgs(argv: string[]): { only?: string[]; customFiles?: string[]; unitOnly: boolean } {
  let only: string[] = []
  let customFiles: string[] = []
  let unitOnly = false
  for (let i = 0; i < argv.length; i++) {
    let arg = argv[i]!
    if (arg === '--unit') {
      unitOnly = true
    } else if (arg === '--only' && i + 1 < argv.length) {
      only.push(argv[++i]!)
    } else if (arg.startsWith('--only=')) {
      only.push(arg.slice('--only='.length))
    } else if (!arg.startsWith('-')) {
      customFiles.push(arg)
    }
  }
  return {
    only: only.length > 0 ? only : undefined,
    customFiles: customFiles.length > 0 ? customFiles : undefined,
    unitOnly,
  }
}

let { only, customFiles, unitOnly } = parseArgs(process.argv.slice(2))

let envConcurrency = Number(process.env.MMS_TEST_CONCURRENCY)
let parallelConcurrency =
  Number.isInteger(envConcurrency) && envConcurrency >= 1
    ? Math.min(16, envConcurrency)
    : Math.min(8, Math.max(3, Math.ceil(os.availableParallelism() * 1.5)))

if (unitOnly) {
  console.log(`[unit] Running ${UNIT_FILES.length} unit suites without DB dependency (concurrency=${parallelConcurrency}, pool=threads)`)
  let unitCode = await runRemixTest({
    cwd: webDir,
    pool: 'threads',
    concurrency: parallelConcurrency,
    only,
    glob: {
      test: UNIT_FILES,
      exclude: ['node_modules/**'],
    },
  })
  process.exit(unitCode)
}

const UNIT_FILE_SET = new Set(UNIT_FILES)

const ISOLATED_DB_URL_ENV_VARS = [
  'MIGRATOR_DATABASE_URL',
  'AUTH_GATEWAY_DATABASE_URL',
  'MMS_GATEWAY_DATABASE_URL',
  'WORKER_DATABASE_URL',
  'MMS_WORKER_DATABASE_URL',
  'AUDIT_SEALER_DATABASE_URL',
  'MMS_SEALER_DATABASE_URL',
  'PGRST_DB_URI',
] as const

let isolatedTestDbName: string | undefined

function configureIsolatedTestDatabase(): void {
  let testDbUrl = process.env.MMS_TEST_DATABASE_URL
  if (!testDbUrl) return

  let testParts = parseDatabaseUrl(testDbUrl)
  let baseDbName = process.env.DATABASE_URL
    ? parseDatabaseUrl(process.env.DATABASE_URL).database
    : undefined
  let pgrstDbName = process.env.PGRST_DB_URI
    ? parseDatabaseUrl(process.env.PGRST_DB_URI).database
    : undefined

  if (testParts.database === baseDbName && (!pgrstDbName || testParts.database === pgrstDbName)) {
    return
  }

  if (!isSafeAppEnv(process.env.APP_ENV) || !isAllowedHost(testParts.host) || !isDisposableDatabaseName(testParts.database)) {
    throw new Error(
      `Refusing to isolate tests onto database "${testParts.database}" on host "${testParts.host}" (APP_ENV=${process.env.APP_ENV ?? 'undefined'}).`,
    )
  }

  process.env.DATABASE_URL = testDbUrl
  for (let envVar of ISOLATED_DB_URL_ENV_VARS) {
    let val = process.env[envVar]
    if (val) {
      process.env[envVar] = withDatabase(val, testParts.database)
    }
  }
  isolatedTestDbName = testParts.database
}

function assertTestDatabaseUpToDate(dbUrl: string, dbName: string): void {
  let expected = listMigrationDirectories()
  let res = psql(
    dbUrl,
    ['-tA', '-c', 'SELECT directory FROM public.schema_migrations ORDER BY directory;'],
    { allowFailure: true },
  )
  if (res.status !== 0) {
    throw new Error(
      `Test database "${dbName}" is not initialized or unreachable. Run: npm run testenv:reset -- --database ${dbName}`,
    )
  }
  let applied = new Set(
    res.stdout
      .split('\n')
      .map((line) => line.trim())
      .filter(Boolean),
  )
  let missing = expected.filter((dir) => !applied.has(dir))
  if (missing.length > 0) {
    throw new Error(
      `Test database "${dbName}" is missing ${missing.length} migration(s) (first: ${missing[0]}). Run: npm run testenv:reset -- --database ${dbName}`,
    )
  }
}

async function findFreeLocalPort(): Promise<number> {
  return await new Promise((resolve, reject) => {
    let server = net.createServer()
    server.unref()
    server.on('error', reject)
    server.listen(0, '127.0.0.1', () => {
      let addr = server.address()
      let port = typeof addr === 'object' && addr ? addr.port : 0
      server.close((err) => (err ? reject(err) : resolve(port)))
    })
  })
}

async function startIsolatedPostgrest(dbName: string): Promise<() => void> {
  let testDbUrl = process.env.MMS_TEST_DATABASE_URL ?? process.env.DATABASE_URL!
  let parsed = parseDatabaseUrl(testDbUrl)
  let port = await findFreeLocalPort()
  let pgrstUrl = `http://127.0.0.1:${port}`
  let keySet = ensureAcceptanceKeys()
  let pgrstDbUri =
    process.env.PGRST_DB_URI ??
    (process.env.LOCAL_AUTHENTICATOR_PASSWORD
      ? `postgres://authenticator:${encodeURIComponent(process.env.LOCAL_AUTHENTICATOR_PASSWORD)}@${parsed.host}:${parsed.port}/${dbName}`
      : `postgres://authenticator@${parsed.host}:${parsed.port}/${dbName}`)

  let pgrstLogPath = path.join(path.dirname(getPostgrestPidFile()), 'postgrest-test.log')
  let pgrstLogFd = fs.openSync(pgrstLogPath, 'a')
  let pgrstProc = spawn('postgrest', [], {
    env: {
      ...(process.env as Record<string, string>),
      PGRST_DB_URI: pgrstDbUri,
      PGRST_DB_SCHEMAS: 'api',
      PGRST_DB_ANON_ROLE: 'web_anon',
      PGRST_SERVER_PORT: String(port),
      PGRST_JWT_AUD: 'mms-api',
      PGRST_JWT_ROLE_CLAIM_KEY: '$.role',
      PGRST_DB_PRE_REQUEST: 'private.pre_request',
      PGRST_OPENAPI_MODE: 'disabled',
      PGRST_JWT_SECRET: process.env.PGRST_JWT_SECRET || `@${keySet.jwksPath}`,
    },
    stdio: ['ignore', pgrstLogFd, pgrstLogFd],
  })
  fs.closeSync(pgrstLogFd)

  let stop = () => {
    if (pgrstProc.exitCode === null && !pgrstProc.killed) {
      pgrstProc.kill('SIGTERM')
    }
  }
  process.on('exit', stop)

  let ready = false
  for (let attempt = 0; attempt < 40; attempt++) {
    if (pgrstProc.exitCode !== null) break
    if ((await probePostgrest(pgrstUrl, 1000)).alive) {
      ready = true
      break
    }
    await new Promise((r) => setTimeout(r, 250))
  }
  if (!ready) {
    stop()
    process.off('exit', stop)
    let logTail = fs.existsSync(pgrstLogPath)
      ? fs.readFileSync(pgrstLogPath, 'utf8').slice(-2000)
      : '(no log output)'
    throw new Error(`Isolated test PostgREST failed to start at ${pgrstUrl}:\n${logTail}`)
  }

  process.env.MMS_PGRST_URL = pgrstUrl
  console.log(`[testenv] Isolated test DB: ${dbName} | PostgREST: ${pgrstUrl}`)

  return () => {
    stop()
    process.off('exit', stop)
  }
}

async function ensurePostgrestForTests(): Promise<() => void> {
  if (isolatedTestDbName) {
    let testDbUrl = process.env.MMS_TEST_DATABASE_URL ?? process.env.DATABASE_URL!
    assertTestDatabaseUpToDate(testDbUrl, isolatedTestDbName)
    return await startIsolatedPostgrest(isolatedTestDbName)
  }
  let pgrstUrl = process.env.MMS_PGRST_URL ?? 'http://127.0.0.1:3001'
  let probe = await probePostgrest(pgrstUrl, 1500)
  if (probe.alive) {
    return () => {}
  }
  await startAcceptanceEnvironment()
  return () => {
    stopPostgrestDaemon()
  }
}

/**
 * Clears accumulated audit_trail rows in a disposable local test database before
 * Phase 3 so genesis sealing and live-DB verification in retention/sealer tests
 * operate on a bounded horizon rather than tens of thousands of stale rows from
 * earlier phases and previous test runs.
 */
async function resetAuditTrailForPhase3(): Promise<void> {
  let dbUrl = process.env.MMS_TEST_DATABASE_URL ?? process.env.DATABASE_URL
  if (!dbUrl || !isSafeAppEnv(process.env.APP_ENV)) return

  let parts = parseDatabaseUrl(dbUrl)
  if (!isAllowedHost(parts.host) || !isDisposableDatabaseName(parts.database)) {
    return
  }

  let client = new Client({ connectionString: dbUrl })
  await client.connect()
  try {
    await client.query('BEGIN')
    await client.query('ALTER TABLE audit_trail.reconciliation_discrepancy DISABLE TRIGGER reconciliation_discrepancy_no_truncate')
    await client.query('ALTER TABLE audit_trail.seal_verification DISABLE TRIGGER seal_verification_no_truncate')
    await client.query('ALTER TABLE audit_trail.seal DISABLE TRIGGER seal_no_truncate')
    await client.query('ALTER TABLE audit_trail.change_log DISABLE TRIGGER change_log_no_truncate')
    await client.query('ALTER TABLE audit_trail.event DISABLE TRIGGER event_no_truncate')
    await client.query(
      'TRUNCATE TABLE audit_trail.reconciliation_discrepancy, audit_trail.seal_verification, audit_trail.seal, audit_trail.change_log, audit_trail.event',
    )
    await client.query('ALTER TABLE audit_trail.event ENABLE TRIGGER event_no_truncate')
    await client.query('ALTER TABLE audit_trail.change_log ENABLE TRIGGER change_log_no_truncate')
    await client.query('ALTER TABLE audit_trail.seal ENABLE TRIGGER seal_no_truncate')
    await client.query('ALTER TABLE audit_trail.seal_verification ENABLE TRIGGER seal_verification_no_truncate')
    await client.query('ALTER TABLE audit_trail.reconciliation_discrepancy ENABLE TRIGGER reconciliation_discrepancy_no_truncate')
    await client.query('COMMIT')
  } catch (err) {
    await client.query('ROLLBACK').catch(() => {})
    throw err
  } finally {
    await client.end().catch(() => {})
  }
}

if (customFiles) {
  let needsDb = customFiles.some((file) => !UNIT_FILE_SET.has(file.replace(/^\.\//, '')))
  if (needsDb) configureIsolatedTestDatabase()
  let cleanup = needsDb ? await ensurePostgrestForTests() : () => {}
  let exitCode = 1
  try {
    exitCode = await runRemixTest({
      cwd: webDir,
      pool: 'threads',
      concurrency: 1,
      only,
      glob: { test: customFiles },
    })
  } finally {
    cleanup()
  }
  process.exit(exitCode)
}

configureIsolatedTestDatabase()
let cleanup = await ensurePostgrestForTests()
let exitCode = 1
try {
  console.log(`[phase 1/3] Running ${PARALLEL_SAFE_FILES.length} isolated suites (concurrency=${parallelConcurrency}, pool=threads)`)
  let parallelCode = await runRemixTest({
    cwd: webDir,
    pool: 'threads',
    concurrency: parallelConcurrency,
    only,
    glob: {
      test: PARALLEL_SAFE_FILES,
      exclude: ['node_modules/**'],
    },
  })

  let laneNames = Object.keys(SERIAL_LANES)
  console.log(`\n[phase 2/3] Running ${ALL_SERIAL_LANE_FILES.length} shared-state suites across ${laneNames.length} disjoint serial lanes (${laneNames.join(', ')})`)
  let laneCodes = await Promise.all(
    laneNames.map((lane) =>
      runRemixTest({
        cwd: webDir,
        pool: 'threads',
        concurrency: 1,
        only,
        glob: {
          test: SERIAL_LANES[lane]!,
          exclude: ['node_modules/**'],
        },
      }),
    ),
  )

  await resetAuditTrailForPhase3()

  let uncategorized = findUncategorizedTestFiles(path.join(webDir, 'app'), 'app')
  let quiescentFiles = [...QUIESCENT_AUDIT_FILES, ...uncategorized]
  console.log(`\n[phase 3/3] Running ${quiescentFiles.length} quiescent audit/uncategorized suites serially (concurrency=1, pool=threads)`)
  let quiescentCode = await runRemixTest({
    cwd: webDir,
    pool: 'threads',
    concurrency: 1,
    only,
    glob: {
      test: quiescentFiles,
      exclude: ['node_modules/**'],
    },
  })

  exitCode =
    parallelCode !== 0 || laneCodes.some((code) => code !== 0) || quiescentCode !== 0 ? 1 : 0
} finally {
  cleanup()
}
process.exit(exitCode)
