import * as fs from 'node:fs'
import * as path from 'node:path'

import { dbDir as defaultDbDir, repoRoot as defaultRepoRoot, schemaNames } from './lib.ts'

// Tests point this at a disposable fixture tree so the forbidden-token rules can be
// exercised without writing into the reviewed migrations.
let dbDir = process.env.MMS_LINT_DB_DIR ?? defaultDbDir
let repoRoot = process.env.MMS_LINT_DB_DIR ? path.resolve(dbDir, '..') : defaultRepoRoot

let errors: string[] = []
let schemas = schemaNames()

let srcDir = path.join(dbDir, 'src')
let srcSchemas = fs
  .readdirSync(srcDir, { withFileTypes: true })
  .filter((entry) => entry.isDirectory() && entry.name !== '_repeatable')
  .map((entry) => entry.name)
  .sort()

for (let schema of schemas) {
  if (!srcSchemas.includes(schema)) errors.push(`db/src/${schema}/ is missing`)
  let schemaDir = path.join(srcDir, schema)
  let sqlFiles = fs.existsSync(schemaDir)
    ? fs.readdirSync(schemaDir).filter((file) => file.endsWith('.sql'))
    : []
  if (sqlFiles.length === 0) errors.push(`db/src/${schema}/ has no .sql source files`)
}
for (let schema of srcSchemas) {
  if (!schemas.includes(schema)) errors.push(`db/src/${schema}/ is not listed in db/schemas.txt`)
}

let bootstrap = fs.readFileSync(path.join(dbDir, 'bootstrap', '02_schemas.sql'), 'utf8')
for (let schema of schemas) {
  if (!new RegExp(`create schema if not exists ${schema}\\b`, 'i').test(bootstrap)) {
    errors.push(`db/bootstrap/02_schemas.sql does not create ${schema}`)
  }
}

let forbidden: Array<[RegExp, string]> = [
  [/\bcreate\s+schema\b/i, 'CREATE SCHEMA'],
  [/\bcreate\s+role\b/i, 'CREATE ROLE'],
  [/\bcreate\s+extension\b/i, 'CREATE EXTENSION'],
  [/\balter\s+.*\bowner\s+to\b/i, 'OWNER TO'],
  [/\brename\s+to\b/i, 'RENAME TO'],
  [
    /\b(serial|bigserial|smallserial)\b/i,
    'SERIAL / BIGSERIAL / SMALLSERIAL (use GENERATED ALWAYS AS IDENTITY instead; see "Where to use identity instead" in AGENTS.md and ADR-0034)',
  ],
]

function walk(directory: string): string[] {
  return fs.readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
    let full = path.join(directory, entry.name)
    return entry.isDirectory() ? walk(full) : [full]
  })
}

// Migrations that predate ADR-0034 genuinely used SERIAL and were converted later;
// they are grandfathered by directory. Nothing merged after this rule may use it.
const PRE_ADR_SERIAL = new Set([
  '20261121T100410Z_core-general-catalogue',
  '20261122T024822Z_fleet-ship-classification-particulars',
  '20261122T025953Z_fleet-ship-breakdown-node',
])

function checkForbidden(file: string): void {
  let sql = fs.readFileSync(file, 'utf8')
  let relative = path.relative(repoRoot, file)
  let migration = relative.match(/^db\/migrations\/([^/]+)\//)?.[1]
  for (let [pattern, label] of forbidden) {
    if (!pattern.test(sql)) continue
    if (String(label).startsWith('SERIAL') && migration && PRE_ADR_SERIAL.has(migration)) continue
    errors.push(`${relative} contains forbidden ${label}`)
  }
}

for (let file of walk(srcDir).filter((file) => file.endsWith('.sql'))) checkForbidden(file)

let migrationsDir = path.join(dbDir, 'migrations')
if (fs.existsSync(migrationsDir)) {
  for (let file of walk(migrationsDir).filter((file) => file.endsWith('.sql'))) checkForbidden(file)
}

let repeatable = path.join(srcDir, '_repeatable')
if (fs.existsSync(repeatable) && fs.readdirSync(repeatable).length > 0) {
  errors.push('db/src/_repeatable/ is expected to be empty')
}

// Inside a SECURITY DEFINER function PostgreSQL switches the execution context to
// the definer, so `session_user` and `current_user` both report the owner
// (mms_owner) no matter who called the function. A guard written as
// `if session_user <> 'worker'` therefore never denies anyone: it compares the
// owner's own name, which is what the owner sees, so the branch is never taken.
// Use private.is_worker() or private.caller_role() instead; see ADR-0017.
//
// Only function bodies are affected. A table column default such as
// `sealed_by text not null default session_user` records the connection that
// inserted the row and is unaffected by the definer switch, so it stays allowed.
function functionEntries(
  sql: string,
): Array<{ name: string; header: string; body: string; footer: string }> {
  let entries: Array<{ name: string; header: string; body: string; footer: string }> = []
  let searchPathMarkers: Array<{ offset: number; schema: string }> = []
  let spRe = /\bset\s+(?:local\s+)?search_path\s*=\s*([a-zA-Z0-9_]+)\s*;/gi
  let spMatch: RegExpExecArray | null
  while ((spMatch = spRe.exec(sql)) !== null) {
    searchPathMarkers.push({ offset: spMatch.index, schema: spMatch[1]!.toLowerCase() })
  }
  let searchPathAt = (offset: number): string | null => {
    let found: string | null = null
    for (let m of searchPathMarkers) {
      if (m.offset > offset) break
      found = m.schema
    }
    return found
  }
  let qualify = (rawName: string, offset: number): string => {
    let clean = rawName.replace(/"/g, '').toLowerCase()
    if (clean.includes('.')) return clean
    let schema = searchPathAt(offset)
    return schema ? `${schema}.${clean}` : clean
  }
  let match: RegExpExecArray | null
  // Attributes (SECURITY DEFINER, SET search_path = '') may appear either before AS
  // or after the closing body delimiter before the statement semicolon.
  // Restricting header spans to [^;]*? prevents quadratic cross-statement backtracking
  // on large consolidated schema files.
  let dollarPattern =
    /\bcreate\s+(?:or\s+replace\s+)?function\s+([a-zA-Z0-9_."]+)\s*(\([^;]*?\)\s+[^;]*?\bas\s+)(\$[A-Za-z_]*\$)([\s\S]*?)\3([^;]*)/gi
  while ((match = dollarPattern.exec(sql)) !== null) {
    entries.push({
      name: qualify(match[1]!, match.index),
      header: match[2]!,
      body: match[4]!,
      footer: match[5] ?? '',
    })
  }
  let singleQuotePattern =
    /\bcreate\s+(?:or\s+replace\s+)?function\s+([a-zA-Z0-9_."]+)\s*(\([^;]*?\)\s+[^;]*?\bas\s+)'((?:''|[^'])*)'([^;]*)/gi
  while ((match = singleQuotePattern.exec(sql)) !== null) {
    entries.push({
      name: qualify(match[1]!, match.index),
      header: match[2]!,
      body: match[3]!.replace(/''/g, "'"),
      footer: match[4] ?? '',
    })
  }
  return entries
}

// ADR-0017 was introduced after these migrations; their caller checks were later
// replaced by private.caller_role(). The declarative source (db/src) is always checked.
const PRE_ADR_CALLER_CHECK_CUTOFF = '20261102T000000Z'

function checkFunctions(file: string): void {
  let relative = path.relative(repoRoot, file)
  let sql = fs.readFileSync(file, 'utf8')
  let migration = relative.match(/^db\/migrations\/([^/]+)\//)?.[1]
  let grandfatherCallerCheck = Boolean(migration && migration < PRE_ADR_CALLER_CHECK_CUTOFF)
  for (let entry of functionEntries(sql)) {
    let attrs = `${entry.header}\n${entry.footer}`
    if (/security\s+definer/i.test(attrs)) {
      if (!/set\s+search_path\s*=\s*''/i.test(attrs)) {
        errors.push(`${relative} (${entry.name}) is SECURITY DEFINER without SET search_path = ''`)
      }
    }
    if (grandfatherCallerCheck || entry.name === 'private.caller_role') continue
    let bodyWithoutComments = entry.body
      .replace(/--[^\n]*/g, '')
      .replace(/\/\*[\s\S]*?\*\//g, '')
    let match = bodyWithoutComments.match(/\b(session_user|current_user)\b/i)
    if (match) {
      errors.push(
        `${relative} (${entry.name}) uses ${match[1]} inside a function body; there it reports the definer, not the caller — use private.is_worker() or private.caller_role()`,
      )
      continue
    }
  }
}

for (let file of walk(srcDir).filter((file) => file.endsWith('.sql'))) checkFunctions(file)
if (fs.existsSync(migrationsDir)) {
  for (let file of walk(migrationsDir).filter((file) => file.endsWith('.sql'))) checkFunctions(file)
}


let ignore = path.join(dbDir, '.pgschemaignore')
if (fs.existsSync(ignore)) {
  let active = fs
    .readFileSync(ignore, 'utf8')
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => line.length > 0 && !line.startsWith('#'))
  if (active.length > 0) errors.push('db/.pgschemaignore has active entries; expected empty')
}

if (errors.length > 0) {
  for (let error of errors) console.error(`lint: ${error}`)
  process.exit(1)
}
console.log(`schema lint passed (${schemas.length} schemas)`)
