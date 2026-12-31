import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import * as fs from 'node:fs'
import * as os from 'node:os'
import * as path from 'node:path'

export const repoRoot = path.resolve(import.meta.dirname, '..', '..')
export const dbDir = path.join(repoRoot, 'db')
export const migrationsDir = path.join(dbDir, 'migrations')

// Load .env if present
try {
  let envFile = path.join(repoRoot, '.env')
  if (fs.existsSync(envFile) && typeof process.loadEnvFile === 'function') {
    process.loadEnvFile(envFile)
  }
} catch {}

export type DatabaseParts = {
  url: string
  host: string
  port: number
  user: string
  password: string
  database: string
}

export function redactDatabaseUrl(url: string): string {
  try {
    let parsed = new URL(url)
    if (parsed.password) {
      parsed.password = '***'
    }
    return parsed.toString()
  } catch {
    return url.replace(/:([^@/]+)@/, ':***@')
  }
}

export function requireDatabaseUrl(): string {
  let url = process.env.DATABASE_URL
  if (!url) {
    throw new Error('DATABASE_URL is required. See docs/testing/native-environment.md')
  }
  return url
}

export function parseDatabaseUrl(url: string): DatabaseParts {
  let parsed = new URL(url)
  let database = parsed.pathname.replace(/^\//, '') || 'postgres'
  let host = parsed.searchParams.get('host') || parsed.hostname || 'localhost'
  return {
    url,
    host,
    port: parsed.port ? Number(parsed.port) : 5432,
    user: decodeURIComponent(parsed.username || 'postgres'),
    password: decodeURIComponent(parsed.password || ''),
    database,
  }
}

export function withDatabase(url: string, database: string): string {
  let parsed = new URL(url)
  parsed.pathname = `/${database}`
  return parsed.toString()
}

export function schemaNames(): string[] {
  return fs
    .readFileSync(path.join(dbDir, 'schemas.txt'), 'utf8')
    .split('\n')
    .map((line) => line.replace(/#.*/, '').trim())
    .filter(Boolean)
}

export function run(
  command: string,
  args: string[],
  options: { cwd?: string; env?: NodeJS.ProcessEnv; allowFailure?: boolean } = {},
): { stdout: string; stderr: string; status: number } {
  let result = spawnSync(command, args, {
    cwd: options.cwd ?? repoRoot,
    env: { ...process.env, ...options.env },
    encoding: 'utf8',
  })
  if (result.error) throw result.error
  let output = {
    stdout: result.stdout ?? '',
    stderr: result.stderr ?? '',
    status: result.status ?? 1,
  }
  if (output.status !== 0 && !options.allowFailure) {
    let safeArgs = args.map((a) => (/^postgres(ql)?:\/\//i.test(a) ? redactDatabaseUrl(a) : a))
    throw new Error(
      `${command} ${safeArgs.join(' ')} failed with exit ${output.status}\n${output.stderr}\n${output.stdout}`,
    )
  }
  return output
}

const ROLE_ENV_VARS: Record<string, string[]> = {
  migrator: ['MIGRATOR_DATABASE_URL'],
  authenticator: ['PGRST_DB_URI'],
  auth_gateway: ['AUTH_GATEWAY_DATABASE_URL', 'MMS_GATEWAY_DATABASE_URL'],
  worker: ['WORKER_DATABASE_URL', 'MMS_WORKER_DATABASE_URL'],
  audit_sealer: ['AUDIT_SEALER_DATABASE_URL', 'MMS_SEALER_DATABASE_URL'],
}

/**
 * Resolves the password for a libpq connection whose URL has no password
 * encoded. Local .env files commonly hold credentialless URLs
 * (`postgresql://postgres@127.0.0.1:5432/mms_acceptance`) and rely on the
 * password carried by the canonical DATABASE_URL or role-specific URLs. Without
 * this fallback, psql/pg_dump would prompt interactively for a password.
 */
function resolvePasswordForRole(
  host: string,
  port: number,
  user: string,
  database: string,
): string | undefined {
  if (process.env.PGPASSWORD) return process.env.PGPASSWORD
  let candidates: string[] = []
  let base = process.env.DATABASE_URL
  if (base) {
    try {
      let parsed = new URL(base)
      if (parsed.password) {
        if (parsed.username === user) {
          return decodeURIComponent(parsed.password)
        }
        candidates.push(decodeURIComponent(parsed.password))
      }
    } catch {}
  }
  for (let envVar of ROLE_ENV_VARS[user] ?? []) {
    let roleUrl = process.env[envVar]
    if (!roleUrl) continue
    try {
      let parsed = new URL(roleUrl)
      if (parsed.password) return decodeURIComponent(parsed.password)
    } catch {}
  }
  if (process.env.MMS_DEV_ROLE_PASSWORD) return process.env.MMS_DEV_ROLE_PASSWORD
  if (process.env.LOCAL_AUTHENTICATOR_PASSWORD && user === 'authenticator') {
    return process.env.LOCAL_AUTHENTICATOR_PASSWORD
  }
  let pgpass = path.join(os.homedir(), '.pgpass')
  if (fs.existsSync(pgpass)) {
    try {
      for (let line of fs.readFileSync(pgpass, 'utf8').split('\n')) {
        line = line.trim()
        if (!line || line.startsWith('#')) continue
        let fields = line.split(':')
        if (fields.length < 5) continue
        let [ph, pp, pd, pu] = fields
        let pass = fields.slice(4).join(':')
        let hostMatch = ph === '*' || ph === host || (ph === 'localhost' && host === '127.0.0.1') || (ph === '127.0.0.1' && host === 'localhost')
        let portMatch = pp === '*' || Number(pp) === port
        let dbMatch = pd === '*' || pd === database
        if (hostMatch && portMatch && dbMatch && (pu === user || pu === '*')) {
          return pass
        }
      }
    } catch {}
  }
  return candidates[0]
}

export function pgEnvFromUrl(url: string): Record<string, string> {
  let parts = parseDatabaseUrl(url)
  let parsed = new URL(url)
  let password =
    parts.password ||
    parsed.searchParams.get('password') ||
    resolvePasswordForRole(parts.host, parts.port, parts.user, parts.database) ||
    (process.env.NODE_ENV === 'test' && parts.user !== 'postgres' ? 'devpassword' : '')
  let pgEnv: Record<string, string> = {
    PGHOST: parts.host,
    PGPORT: String(parts.port),
    PGUSER: parts.user,
    PGDATABASE: parts.database,
  }
  if (password) {
    pgEnv.PGPASSWORD = password
  } else if (parts.user === 'postgres') {
    // Never let psql/pg_dump prompt interactively for a password. Fail fast
    // with an actionable message instead.
    throw new Error(
      `No password found for PostgreSQL user "postgres" connecting to ${parts.host}:${parts.port}/${parts.database}. Set DATABASE_URL with a password or configure PGPASSWORD/~/.pgpass.`,
    )
  }
  let sslmode = parsed.searchParams.get('sslmode')
  if (sslmode) pgEnv.PGSSLMODE = sslmode
  let options = parsed.searchParams.get('options')
  if (options) pgEnv.PGOPTIONS = options
  let connectTimeout = parsed.searchParams.get('connect_timeout')
  if (connectTimeout) pgEnv.PGCONNECT_TIMEOUT = connectTimeout
  let appName = parsed.searchParams.get('application_name')
  if (appName) pgEnv.PGAPPNAME = appName
  return pgEnv
}

export function psql(
  url: string,
  args: string[],
  options: { cwd?: string; allowFailure?: boolean } = {},
): { stdout: string; stderr: string; status: number } {
  return run(
    'psql',
    ['-v', 'ON_ERROR_STOP=1', ...args],
    {
      cwd: options.cwd,
      allowFailure: options.allowFailure,
      env: pgEnvFromUrl(url),
    },
  )
}

export const SAFE_DB_IDENT = /^[a-zA-Z_][a-zA-Z0-9_]*$/
const SAFE_SCRATCH_DB = /^(?:mms_(?:acceptance|test|check|plan|baseline|spike_[a-z0-9_]+)|.+_(?:acceptance|test|drill|scratch|restore))$/i
const SAFE_RECREATE_HOSTS = new Set(['localhost', '127.0.0.1', '::1', '/tmp', '/var/run/postgresql'])

export function recreateDatabase(
  url: string,
  database: string,
  options: { allowDevReset?: boolean } = {},
): void {
  if (!SAFE_DB_IDENT.test(database)) {
    throw new Error(`Invalid database identifier: ${database}`)
  }
  let appEnv = (process.env.APP_ENV ?? 'local').toLowerCase().trim()
  let nodeEnv = (process.env.NODE_ENV ?? 'development').toLowerCase().trim()
  if (appEnv === 'production' || nodeEnv === 'production') {
    throw new Error(`Refusing to drop and recreate "${database}" in production environment`)
  }
  let parts = parseDatabaseUrl(url)
  let cleanHost = parts.host.toLowerCase().trim()
  if (!SAFE_RECREATE_HOSTS.has(cleanHost) && !cleanHost.startsWith('/')) {
    throw new Error(`Refusing to drop and recreate "${database}" on non-local host "${parts.host}"`)
  }
  let lower = database.toLowerCase()
  if (lower === 'postgres' || lower === 'template0' || lower === 'template1' || lower.includes('prod') || lower.includes('live')) {
    throw new Error(`Refusing to drop protected database "${database}"`)
  }
  if (!options.allowDevReset && !SAFE_SCRATCH_DB.test(database)) {
    throw new Error(
      `Refusing to drop non-disposable database "${database}". Pass a scratch/test/acceptance DB name or use db:reset -- --force.`,
    )
  }
  let adminUrl = withDatabase(url, 'postgres')
  psql(adminUrl, ['-c', `drop database if exists "${database}" with (force)`])
  psql(adminUrl, ['-c', `create database "${database}" encoding 'UTF8' template template0`])
  psql(adminUrl, ['-c', `alter database "${database}" set timezone to 'UTC'`])
  psql(adminUrl, ['-c', `grant create on database "${database}" to mms_owner`], { allowFailure: true })
}

export function applyBootstrap(url: string): void {
  run(process.execPath, [path.join(dbDir, 'scripts', 'bootstrap.ts')], {
    env: { DATABASE_URL: url },
  })
}

export function schemaSourceFiles(schema: string): string[] {
  let schemaDir = path.join(dbDir, 'src', schema)
  return fs
    .readdirSync(schemaDir)
    .filter((file) => file.endsWith('.sql'))
    .sort()
    .map((file) => path.join(schemaDir, file))
}

export function applySchemaSources(url: string): void {
  for (let schema of schemaNames()) {
    let schemaDir = path.join(dbDir, 'src', schema)
    let files = schemaSourceFiles(schema)
    if (files.length === 0) {
      throw new Error(`No SQL files in ${schemaDir}`)
    }
    for (let file of files) {
      psql(url, ['-c', 'set role mms_owner', '-c', 'set check_function_bodies = off', '-c', "set search_path = ''", '-f', path.basename(file)], {
        cwd: schemaDir,
      })
    }
  }
}

export function buildPlanDatabase(url: string, database: string): string {
  let planUrl = withDatabase(url, database)
  recreateDatabase(url, database)
  applyBootstrap(planUrl)
  applySchemaSources(planUrl)
  return planUrl
}

export function applyMigrations(
  url: string,
  options: { skipSeeds?: boolean; target?: string; migrationsDir?: string } = {},
): void {
  run(process.execPath, [path.join(dbDir, 'scripts', 'migrate.ts')], {
    env: {
      DATABASE_URL: url,
      ...(options.skipSeeds ? { SKIP_SEEDS: '1' } : {}),
      ...(options.target ? { MIGRATE_TARGET: options.target } : {}),
      ...(options.migrationsDir ? { MMS_TEST_MIGRATIONS_DIR: options.migrationsDir } : {}),
    },
  })
}

export type PgschemaPlan = {
  schema: string
  sql: string
  human: string
  json: string
  stderr: string
  status: number
}

/**
 * Plans a schema. A non-zero exit from pgschema is always a gate failure: callers
 * must never have to remember to inspect `.status`, or a crashed diff that printed
 * nothing would be read as "no drift".
 */
export function pgschemaPlan(
  baselineUrl: string,
  planUrl: string,
  schema: string,
): PgschemaPlan {
  let dir = fs.mkdtempSync(path.join(os.tmpdir(), `mms-desired-${schema}-`))
  let desiredFile = path.join(dir, 'desired.sql')
  let sources = schemaSourceFiles(schema)
  if (sources.length === 0) throw new Error(`No SQL files for schema ${schema}`)
  fs.writeFileSync(
    desiredFile,
    sources
      .map((file) => `-- ${path.basename(file)}\n${fs.readFileSync(file, 'utf8')}`)
      .join('\n\n'),
  )
  try {
    let plan = pgschemaPlanFile(baselineUrl, planUrl, schema, desiredFile)
    if (plan.status !== 0) {
      throw new Error(
        `pgschema plan for schema "${schema}" failed (exit ${plan.status}):\n${plan.stderr}\n${plan.human}`,
      )
    }
    return plan
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
}

export function pgschemaPlanFile(
  baselineUrl: string,
  planUrl: string,
  schema: string,
  desiredFile: string,
): PgschemaPlan {
  let baseline = parseDatabaseUrl(baselineUrl)
  let plan = parseDatabaseUrl(planUrl)
  let dir = fs.mkdtempSync(path.join(os.tmpdir(), `mms-plan-${schema}-`))
  let sqlFile = path.join(dir, 'plan.sql')
  let humanFile = path.join(dir, 'plan.txt')
  let jsonFile = path.join(dir, 'plan.json')
  let args = [
    'plan',
    '--host',
    baseline.host,
    '--port',
    String(baseline.port),
    '--user',
    baseline.user,
    '--db',
    baseline.database,
    '--plan-host',
    plan.host,
    '--plan-port',
    String(plan.port),
    '--plan-user',
    plan.user,
    '--plan-db',
    plan.database,
    '--schema',
    schema,
    '--file',
    desiredFile,
    '--output-sql',
    sqlFile,
    '--output-human',
    humanFile,
    '--output-json',
    jsonFile,
    '--no-color',
  ]
  let result = run('pgschema', args, {
    allowFailure: true,
    env: baseline.password ? { PGPASSWORD: baseline.password } : undefined,
  })
  let read = (file: string) => (fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '')
  let planResult = {
    schema,
    sql: read(sqlFile).trim(),
    human: read(humanFile).trim(),
    json: read(jsonFile).trim(),
    stderr: result.stderr.trim(),
    status: result.status,
  }
  fs.rmSync(dir, { recursive: true, force: true })
  return planResult
}

export function pgschemaVersion(): string {
  let result = run('pgschema', ['--version'])
  let match = result.stdout.match(/(\d+\.\d+\.\d+)/)
  return match ? match[1] : 'unknown'
}

export function splitMigrationSql(sql: string): { transactional: string; nontx: string[] } {
  let withoutWait = sql.replace(/--\s*pgschema:wait[\s\S]*?;\s*/gi, '')
  let nontx: string[] = []
  let transactional = withoutWait.replace(
    /(?:CREATE|DROP)\s+(?:UNIQUE\s+)?INDEX\s+CONCURRENTLY[\s\S]*?;/gi,
    (statement) => {
      nontx.push(statement.trim())
      return ''
    },
  )
  return { transactional: transactional.trim(), nontx }
}

export function applySeeds(url: string): void {
  let seedDir = path.join(repoRoot, 'db', 'seed')
  if (!fs.existsSync(seedDir)) return
  for (let file of fs.readdirSync(seedDir).filter((name) => name.endsWith('.sql')).sort()) {
    psql(url, ['-c', 'set role mms_owner', '-f', path.join(seedDir, file)])
  }
}

export function listMigrationDirectories(dir = migrationsDir): string[] {
  return fs
    .readdirSync(dir, { withFileTypes: true })
    .filter((entry) => entry.isDirectory())
    .map((entry) => entry.name)
    .sort()
}

export function hashMigrationDirectory(dirPath: string): string {
  let hash = createHash('sha256')
  for (let file of fs.readdirSync(dirPath).sort()) {
    let full = path.join(dirPath, file)
    if (!fs.statSync(full).isFile()) continue
    hash.update(file)
    hash.update('\0')
    hash.update(fs.readFileSync(full))
    hash.update('\0')
  }
  return hash.digest('hex')
}

export function runPgTapTests(url: string): boolean {
  let testsDir = path.join(dbDir, 'tests')
  let failed = false
  for (let file of fs.readdirSync(testsDir).filter((name) => name.endsWith('.sql')).sort()) {
    console.log(`running ${file}`)
    let result = psql(url, ['-f', path.join(testsDir, file)])
    if (/\bnot ok\b/.test(result.stdout) || result.status !== 0) {
      console.error(result.stdout)
      console.error(result.stderr)
      failed = true
    }
  }
  return !failed
}

export const REQUIRED_DB_ROLES = [
  'migrator',
  'authenticator',
  'auth_gateway',
  'worker',
  'audit_sealer',
  'mms_owner',
  'int_surveyor',
  'ext_user',
] as const

export function getPostgrestPidFile(): string {
  return path.join(
    os.tmpdir(),
    `mms-postgrest-${createHash('sha256').update(repoRoot).digest('hex').slice(0, 12)}.pid`,
  )
}

export const APPROVED_POSTGREST_VERSIONS = ['16.5', '16.6'] as const

export function checkPostgrestBinaryVersion(): {
  version: string
  major: number
  minor: number
  matchesBaseline: boolean
} {
  let res = spawnSync('postgrest', ['--version'], { encoding: 'utf8' })
  let output = (res.stdout ?? '').trim()
  let match = output.match(/PostgREST (\d+)\.(\d+)/)
  let major = match ? Number.parseInt(match[1]!, 10) : 0
  let minor = match ? Number.parseInt(match[2]!, 10) : 0
  return {
    version: output || 'unknown',
    major,
    minor,
    matchesBaseline: major === 16 && (minor === 5 || minor === 6),
  }
}

export async function probePostgrest(
  pgrstUrl: string,
  timeoutMs = 2000,
): Promise<{ alive: boolean; status?: number; serverHeader: string }> {
  let controller = new AbortController()
  let timer = setTimeout(() => controller.abort(), timeoutMs)
  try {
    let res = await fetch(`${pgrstUrl}/`, { signal: controller.signal })
    return {
      alive: res.status === 200 || res.status === 404,
      status: res.status,
      serverHeader: res.headers.get('server') ?? '',
    }
  } catch {
    return { alive: false, serverHeader: '' }
  } finally {
    clearTimeout(timer)
  }
}

/**
 * Advances the EventReconciler baseline past database seed/fixture setup so
 * runtime reconciliation checks application activity rather than DBA seeding.
 */
export function recordReconciliationBaseline(url: string, baseline: string): void {
  let safeBaseline = baseline.replaceAll("'", "''")
  psql(url, [
    '-c',
    `do $$
declare
  v_horizon xid8;
begin
  if to_regclass('audit_trail.reconciliation_run') is not null then
    v_horizon := pg_snapshot_xmax(pg_current_snapshot());
    set local role audit_sealer;
    insert into audit_trail.reconciliation_run (
      window_start, window_end, from_xid, to_xid,
      checked_change_count, checked_event_count, discrepancy_count, status, detail
    ) values (
      clock_timestamp(), clock_timestamp(), v_horizon, v_horizon,
      0, 0, 0, 'clean', jsonb_build_object('baseline', '${safeBaseline}')
    );
  end if;
end $$;`,
  ])
}

/**
 * Checks pgschema diagnostics (stderr, plan summary header before DDL, and SQL
 * comment lines) for warnings without false-positiving on SQL identifiers such as
 * PL/pgSQL variable names inside function bodies.
 */
export function hasPgschemaWarning(plan: { human: string; stderr: string }): boolean {
  if (/\bwarning\b/i.test(plan.stderr)) return true
  let [header = '', ddl = ''] = plan.human.split(/\r?\nDDL to be executed:/i)
  if (/\bwarning\b/i.test(header)) return true
  return ddl
    .split(/\r?\n/)
    .some((line) => /^\s*--/.test(line) && /\bwarning\b/i.test(line))
}
