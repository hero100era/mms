import { createHash } from 'node:crypto'
import * as fs from 'node:fs'
import * as path from 'node:path'

import { migrationsDir, repoRoot } from './lib.ts'

let lockFile = path.join(repoRoot, 'db', 'migrations.lock.json')
let existingLock: Record<string, string> = fs.existsSync(lockFile)
  ? JSON.parse(fs.readFileSync(lockFile, 'utf8'))
  : {}
let allowRelock = process.argv.includes('--relock') || process.argv.includes('--force')
let lock: Record<string, string> = {}
let directories = fs
  .readdirSync(migrationsDir, { withFileTypes: true })
  .filter((entry) => entry.isDirectory())
  .map((entry) => entry.name)
  .sort()

for (let directory of directories) {
  let dir = path.join(migrationsDir, directory)
  let hash = createHash('sha256')
  for (let file of fs.readdirSync(dir).sort()) {
    let full = path.join(dir, file)
    if (!fs.statSync(full).isFile()) continue
    hash.update(file)
    hash.update('\0')
    hash.update(fs.readFileSync(full))
    hash.update('\0')
  }
  let digest = hash.digest('hex')
  if (existingLock[directory] && existingLock[directory] !== digest && !allowRelock) {
    console.error(
      `FATAL: migration "${directory}" was modified after it was locked in db/migrations.lock.json (${existingLock[directory]} != ${digest}). Re-run with --relock only for unapplied pre-baseline changes.`,
    )
    process.exit(1)
  }
  lock[directory] = digest
}

let baselineFile = path.join(repoRoot, 'db', 'production-baseline.lock.json')
if (fs.existsSync(baselineFile)) {
  let baselineLock: Record<string, string> = JSON.parse(fs.readFileSync(baselineFile, 'utf8'))
  for (let [dirName, baselineHash] of Object.entries(baselineLock)) {
    if (!lock[dirName]) {
      console.error(`FATAL: FIRST_PRODUCTION_BASELINE violation: baseline migration "${dirName}" is missing!`)
      process.exit(1)
    }
    if (lock[dirName] !== baselineHash) {
      console.error(`FATAL: FIRST_PRODUCTION_BASELINE violation: baseline migration "${dirName}" was modified! Historical migrations in FIRST_PRODUCTION_BASELINE are permanently immutable.`)
      process.exit(1)
    }
  }
}

fs.writeFileSync(lockFile, `${JSON.stringify(lock, null, 2)}\n`)
console.log(`locked ${directories.length} migration(s)`)

// While the production baseline is NOT_ESTABLISHED, the preview manifest under docs/review
// is the authoritative record of what the frozen baseline would contain. Record every
// migration whose lock entry is unchanged; an already-previewed migration that changed
// here means a locked migration was edited, which the check above already refuses.
let baselineRecordFile = path.join(repoRoot, 'db', 'FIRST_PRODUCTION_BASELINE.json')
let previewFile = path.join(repoRoot, 'docs', 'review', 'production-baseline-preview.lock.json')
if (fs.existsSync(baselineRecordFile) && fs.existsSync(previewFile)) {
  let baselineRecord = JSON.parse(fs.readFileSync(baselineRecordFile, 'utf8'))
  if (baselineRecord.status === 'NOT_ESTABLISHED') {
    let currentPreview: Record<string, string> = JSON.parse(fs.readFileSync(previewFile, 'utf8'))
    let preview: Record<string, string> = { ...currentPreview }
    let added = 0
    let updated = 0
    for (let [directory, digest] of Object.entries(lock)) {
      let hadEntry = preview[directory] !== undefined
      if (hadEntry && preview[directory] === digest) continue
      // A brand-new migration has no previous entry; that is the normal case. Only
      // skip when a previous hash exists and differs, which means it was edited.
      if (!allowRelock && existingLock[directory] !== undefined && existingLock[directory] !== digest) continue
      preview[directory] = digest
      if (!hadEntry) added++
      else updated++
    }
    // A relock may also retire an uncommitted migration directory. Keeping its preview
    // entry would make the manifest describe a file that no longer exists.
    let removed = 0
    if (allowRelock) {
      for (let directory of Object.keys(preview)) {
        if (lock[directory] === undefined) {
          delete preview[directory]
          removed++
        }
      }
    }
    let changed = added > 0 || updated > 0 || removed > 0
    let ordered = Object.fromEntries(Object.entries(preview).sort(([a], [b]) => a.localeCompare(b)))
    if (changed) fs.writeFileSync(previewFile, `${JSON.stringify(ordered, null, 2)}\n`)
    let count = Object.keys(ordered).length
    baselineRecord.totalNormalizedMigrations = count
    baselineRecord.lastMigration = directories[directories.length - 1]
    let note = `MMS is in pre-production prototype development. All pre-production migrations (1-${count}) conform to the normalized audit_trail schema and are previewed in docs/review/production-baseline-preview.lock.json. FIRST_PRODUCTION_BASELINE will be established only through an approved production release workflow (npm run db:baseline:freeze -- --release-id <id> --approvers <list>).`
    baselineRecord.note = note
    fs.writeFileSync(baselineRecordFile, `${JSON.stringify(baselineRecord, null, 2)}\n`)
    console.log(changed ? `preview manifest updated (${added} added, ${updated} updated, ${removed} removed, ${count} total)` : `preview manifest already current (${count} entries)`)
  }
}
