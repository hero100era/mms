import * as os from 'node:os'
import * as path from 'node:path'
import { runRemixTest } from 'remix/test/cli'
import { probePostgrest } from '../db/scripts/lib.ts'
import { startAcceptanceEnvironment } from './testenv-start.ts'
import { stopPostgrestDaemon } from './testenv-stop.ts'

process.env.NODE_ENV ??= 'test'
process.env.APP_ENV ??= 'test'

const webDir = path.resolve(import.meta.dirname, '..', 'apps', 'web')

/**
 * Suites verified to have no shared-table or global-state races:
 * - Pure unit tests (no PostgreSQL access)
 * - Integration tests using disjoint UUID prefixes, client IPs, and scratch DBs
 *
 * Any test file NOT listed here automatically runs in Phase 2 with
 * `concurrency: 1`, so newly added integration tests remain serialized by default.
 */
const UNIT_FILES = [
  // Pure unit tests (no DB)
  'app/actions/catalog-cache.test.ts',
  'app/actions/context.test.ts',
  'app/actions/errors.test.ts',
  'app/actions/loaders.test.ts',
  'app/actions/utils.test.ts',
  'app/actions/validation.test.ts',
  'app/audit_trail/canonical.test.ts',
  'app/audit_trail/r7-4-worm-audit.test.ts',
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
  'app/jobs/runtime.test.ts',
  'app/jobs/scheduler.test.ts',
  'app/jobs/survey-scope-attachment.test.ts',
  'app/middleware/public-paths.test.ts',
  'app/middleware/request-context.test.ts',
  'app/r7-5-r8-release-gate.test.ts',
  'app/storage/azure-blob.test.ts',
  'app/storage/scanner.test.ts',
  'app/storage/sniff.test.ts',
  'app/version-pins.test.ts',
]

const DB_PARALLEL_FILES = [
  // Disjoint-entity DB/HTTP tests
  'app/actions/controller.test.ts',
  'app/actions/dev-login.test.ts',
  'app/actions/jwks.test.ts',
  'app/actions/proposals.test.ts',
  'app/actions/r4-2-response.test.ts',
  'app/actions/r4-3-body-limits.test.ts',
  'app/actions/r5-3-admin-controls.test.ts',
  'app/actions/r6-sod.test.ts',
  'app/actions/ships.test.ts',
  'app/actions/step-up-throttle.test.ts',
  'app/actions/step-up.test.ts',
  'app/actions/survey.test.ts',
  'app/actions/uploads.test.ts',
  'app/actions/workflow-concurrency.test.ts',
  'app/auth/session-storage.test.ts',
  'app/db/freeze-lifecycle.test.ts',
  'app/jobs/break-glass-alerts.test.ts',
  'app/middleware/require-break-glass.test.ts',
  'app/middleware/security-headers.test.ts',
]

const PARALLEL_SAFE_FILES = [...UNIT_FILES, ...DB_PARALLEL_FILES]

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

let parallelConcurrency = Math.min(8, Math.max(2, os.availableParallelism()))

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

async function ensurePostgrestForTests(): Promise<() => void> {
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

if (customFiles) {
  let needsDb = customFiles.some((file) => !UNIT_FILE_SET.has(file.replace(/^\.\//, '')))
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

let cleanup = await ensurePostgrestForTests()
let exitCode = 1
try {
  console.log(`[phase 1/2] Running ${PARALLEL_SAFE_FILES.length} isolated suites (concurrency=${parallelConcurrency}, pool=threads)`)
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

  console.log('\n[phase 2/2] Running shared-state suites serially (concurrency=1, pool=threads)')
  let serialCode = await runRemixTest({
    cwd: webDir,
    pool: 'threads',
    concurrency: 1,
    only,
    glob: {
      test: ['**/*.test{,.e2e,.browser}.{ts,tsx}'],
      exclude: ['node_modules/**', ...PARALLEL_SAFE_FILES],
    },
  })

  exitCode = parallelCode !== 0 || serialCode !== 0 ? 1 : 0
} finally {
  cleanup()
}
process.exit(exitCode)
