import { createHash } from 'node:crypto'
import * as fs from 'node:fs'
import * as os from 'node:os'
import * as path from 'node:path'

import {
  listMigrationDirectories,
  migrationsDir as defaultMigrationsDir,
  pgschemaVersion as getPgschemaVersion,
  psql,
  repoRoot,
  requireDatabaseUrl,
  SAFE_DB_IDENT,
  withDatabase,
} from './lib.ts'

const migrationsDir =
  process.env.MMS_FREEZE_TEST_MODE === 'true' && process.env.MMS_TEST_MIGRATIONS_DIR
    ? process.env.MMS_TEST_MIGRATIONS_DIR
    : defaultMigrationsDir

function resolveDatabaseUrl(argv: string[]): string {
  let baseUrl = requireDatabaseUrl()
  let database: string | undefined
  for (let i = 0; i < argv.length; i++) {
    let arg = argv[i]!
    if (arg === '--database') {
      let value = argv[i + 1]
      if (!value || value.startsWith('--')) {
        throw new Error('--database requires a database name')
      }
      database = value
      i++
    } else if (arg.startsWith('--database=')) {
      database = arg.slice('--database='.length)
    } else {
      throw new Error(`Unknown argument: ${arg}`)
    }
  }
  if (!database) return baseUrl
  if (!SAFE_DB_IDENT.test(database)) {
    throw new Error(`Invalid database identifier: ${database}`)
  }
  return withDatabase(baseUrl, database)
}

const databaseUrl = resolveDatabaseUrl(process.argv.slice(2))
const pgschemaVersion = process.env.PGSCHEMA_VERSION ?? getPgschemaVersion()

function sha256(text: string): string {
  return createHash('sha256').update(text).digest('hex')
}

function ensureLedger(): void {
  psql(databaseUrl, [
    '-c',
    'set role mms_owner',
    '-c',
    `create table if not exists public.schema_migrations (
       directory text primary key,
       sha256 text not null,
       applied_at timestamptz not null default now(),
       applied_by text not null default session_user,
       pgschema_version text,
       result text not null default 'applied'
         constraint schema_migrations_result_ck check (result in ('pending', 'applied'))
     )`,
    '-c',
    `create table if not exists public.schema_migration_statements (
       directory text not null references public.schema_migrations(directory) on delete cascade,
       statement_index integer not null,
       sha256 text not null,
       applied_at timestamptz not null default now(),
       primary key (directory, statement_index)
     )`,
  ])
}

function appliedMigrations(): Map<string, { sha256: string; result: string }> {
  let result = psql(databaseUrl, [
    '-Atq',
    '-c',
    'set role mms_owner',
    '-c',
    "select directory || '|' || sha256 || '|' || result from public.schema_migrations order by directory",
  ])
  let map = new Map<string, { sha256: string; result: string }>()
  for (let line of result.stdout.split('\n').map((l) => l.trim()).filter(Boolean)) {
    let [dir, digest, status] = line.split('|')
    if (dir) {
      map.set(dir, { sha256: digest ?? '', result: status ?? 'applied' })
    }
  }
  return map
}

function migrationFiles(directory: string): string[] {
  let dir = path.join(migrationsDir, directory)
  return ['pre.sql', 'schema.sql', 'post.sql']
    .map((file) => path.join(dir, file))
    .filter((file) => fs.existsSync(file))
}

function migrationHashFiles(directory: string): string[] {
  let dir = path.join(migrationsDir, directory)
  return ['pre.sql', 'schema.sql', 'post.sql', 'nontx.sql']
    .map((file) => path.join(dir, file))
    .filter((file) => fs.existsSync(file))
}

function psqlWithVars(
  sql: string,
  vars: Record<string, string>,
  extraArgs: string[] = [],
  options: { cwd?: string } = {},
) {
  let tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'mms-migrate-var-'))
  let temp = path.join(tmpDir, 'query.sql')
  fs.writeFileSync(temp, sql)
  let varArgs: string[] = []
  for (let [key, value] of Object.entries(vars)) {
    varArgs.push('-v', `${key}=${value}`)
  }
  try {
    return psql(databaseUrl, [...extraArgs, ...varArgs, '-f', temp], options)
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true })
  }
}

export function splitSqlStatements(sql: string): string[] {
  let statements: string[] = []
  let buf = ''
  let i = 0
  let n = sql.length
  let inSingle = false
  let singleEscape = false
  let inDouble = false
  let dollarTag: string | null = null
  let blockCommentDepth = 0

  while (i < n) {
    let ch = sql[i]!
    let next = i + 1 < n ? sql[i + 1]! : ''

    if (blockCommentDepth > 0) {
      if (ch === '/' && next === '*') {
        blockCommentDepth++
        i += 2
        continue
      }
      if (ch === '*' && next === '/') {
        blockCommentDepth--
        i += 2
        continue
      }
      i++
      continue
    }

    if (inSingle) {
      buf += ch
      if (singleEscape && ch === '\\' && i + 1 < n) {
        buf += next
        i += 2
        continue
      }
      if (ch === "'" && next === "'") {
        buf += next
        i += 2
        continue
      }
      if (ch === "'") {
        inSingle = false
        singleEscape = false
      }
      i++
      continue
    }

    if (inDouble) {
      buf += ch
      if (ch === '"' && next === '"') {
        buf += next
        i += 2
        continue
      }
      if (ch === '"') {
        inDouble = false
      }
      i++
      continue
    }

    if (dollarTag !== null) {
      if (sql.startsWith(dollarTag, i)) {
        buf += dollarTag
        i += dollarTag.length
        dollarTag = null
        continue
      }
      buf += ch
      i++
      continue
    }

    // Top-level state
    if (ch === '-' && next === '-') {
      i += 2
      while (i < n && sql[i] !== '\n') i++
      continue
    }
    if (ch === '/' && next === '*') {
      blockCommentDepth = 1
      i += 2
      continue
    }
    if ((ch === 'E' || ch === 'e') && next === "'") {
      buf += ch + next
      inSingle = true
      singleEscape = true
      i += 2
      continue
    }
    if (ch === "'") {
      buf += ch
      inSingle = true
      singleEscape = false
      i++
      continue
    }
    if (ch === '"') {
      buf += ch
      inDouble = true
      i++
      continue
    }
    if (ch === '$') {
      let tagMatch = sql.slice(i).match(/^\$[A-Za-z_][A-Za-z0-9_]*\$|^\$\$/)
      if (tagMatch) {
        dollarTag = tagMatch[0]
        buf += dollarTag
        i += dollarTag.length
        continue
      }
    }
    if (ch === ';') {
      let trimmed = buf.trim()
      if (trimmed.length > 0) statements.push(trimmed)
      buf = ''
      i++
      continue
    }

    buf += ch
    i++
  }

  let tail = buf.trim()
  if (tail.length > 0) statements.push(tail)
  return statements
}

function appliedNontxIndices(directory: string): Set<number> {
  let out = psqlWithVars(
    "set role mms_owner;\nselect statement_index from public.schema_migration_statements where directory = :'directory';\n",
    { directory },
    ['-Atq'],
  ).stdout
  return new Set(
    out
      .split('\n')
      .map((s) => s.trim())
      .filter(Boolean)
      .map((s) => Number.parseInt(s, 10))
      .filter((n) => Number.isInteger(n)),
  )
}

function applyNontxStatements(directory: string): number {
  let nontx = path.join(migrationsDir, directory, 'nontx.sql')
  if (!fs.existsSync(nontx)) return 0
  let statements = splitSqlStatements(fs.readFileSync(nontx, 'utf8'))
  let done = appliedNontxIndices(directory)
  let executed = 0
  statements.forEach((statement, index) => {
    if (done.has(index)) return
    psql(databaseUrl, ['-c', 'set role mms_owner', '-c', statement])
    psqlWithVars(
      "set role mms_owner;\ninsert into public.schema_migration_statements (directory, statement_index, sha256) values (:'directory', :'statement_index'::integer, :'sha256') on conflict do nothing;\n",
      {
        directory,
        statement_index: String(index),
        sha256: sha256(statement),
      },
    )
    executed++
  })
  return executed
}

function migrationHash(files: string[]): string {
  let hash = createHash('sha256')
  for (let file of files) {
    hash.update(path.basename(file))
    hash.update('\0')
    hash.update(fs.readFileSync(file))
    hash.update('\0')
  }
  return hash.digest('hex')
}

function applyMigration(directory: string): void {
  let files = migrationFiles(directory)
  let schemaFile = path.join(migrationsDir, directory, 'schema.sql')
  if (!fs.existsSync(schemaFile)) {
    throw new Error(`Migration ${directory} has no schema.sql`)
  }

  let sql = ['begin;', 'set local role mms_owner;', "set local check_function_bodies = off;", "set local lock_timeout = '5s';"]
  for (let file of files) {
    sql.push(`\\i '${file.replaceAll("'", "''")}'`)
  }
  let hashFiles = migrationHashFiles(directory)
  sql.push(
    // The transactional part committed, but nontx.sql has not run yet. Record that
    // honestly so a crash mid-migration cannot leave the ledger claiming success.
    "insert into public.schema_migrations (directory, sha256, applied_by, pgschema_version, result) values (:'directory', :'sha256', session_user, :'pgschema_version', 'pending');",
  )
  sql.push('commit;')

  let tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'mms-migrate-'))
  let temp = path.join(tmpDir, `${directory}.sql`)
  fs.writeFileSync(temp, sql.join('\n'))
  try {
    psql(
      databaseUrl,
      [
        '-v',
        `directory=${directory}`,
        '-v',
        `sha256=${migrationHash(hashFiles)}`,
        '-v',
        `pgschema_version=${pgschemaVersion}`,
        '-f',
        temp,
      ],
      { cwd: repoRoot },
    )
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true })
  }

  applyNontxStatements(directory)
  markApplied(directory)
}

function markApplied(directory: string): void {
  psqlWithVars(
    "set role mms_owner;\nupdate public.schema_migrations set result = 'applied' where directory = :'directory';\n",
    { directory },
  )
}

ensureLedger()

let applied = appliedMigrations()
let targetMigration = process.env.MIGRATE_TARGET
let directories = listMigrationDirectories(migrationsDir)

let missingOnDisk = [...applied.keys()].filter((dir) => !directories.includes(dir))
if (missingOnDisk.length > 0) {
  throw new Error(
    `Applied migration(s) recorded in public.schema_migrations are missing from disk: ${missingOnDisk.join(', ')}`,
  )
}

let count = 0
for (let directory of directories) {
  if (targetMigration && directory > targetMigration) break
  if (applied.has(directory)) {
    let diskSha = migrationHash(migrationHashFiles(directory))
    let recorded = applied.get(directory)
    let recordedSha = recorded?.sha256
    if (recordedSha && recordedSha !== diskSha) {
      throw new Error(
        `Applied migration ${directory} was modified on disk (DB sha256=${recordedSha}, disk sha256=${diskSha}). Add a new forward migration instead of modifying applied migrations.`,
      )
    }
    if (recorded?.result === 'applied') {
      continue
    }
    let resumed = applyNontxStatements(directory)
    if (resumed > 0) console.log(`resumed ${resumed} nontx statement(s) for ${directory}`)
    markApplied(directory)
    continue
  }
  console.log(`applying ${directory}`)
  applyMigration(directory)
  count++
}

let seedDir = path.join(repoRoot, 'db', 'seed')
if (process.env.SKIP_SEEDS !== '1' && fs.existsSync(seedDir)) {
  for (let file of fs.readdirSync(seedDir).filter((name) => name.endsWith('.sql')).sort()) {
    console.log(`seeding ${file}`)
    psql(databaseUrl, ['-c', 'set role mms_owner', '-f', path.join(seedDir, file)])
  }
}

psql(databaseUrl, ['-c', "NOTIFY pgrst, 'reload schema';"], { allowFailure: true })
console.log(count === 0 ? 'no pending migrations' : `applied ${count} migration(s)`)
