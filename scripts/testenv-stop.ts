import * as fs from 'node:fs'
import * as os from 'node:os'
import { createHash } from 'node:crypto'
import { spawnSync } from 'node:child_process'
import path from 'node:path'

const repoRoot = path.resolve(import.meta.dirname, '..')
const pgrstPidFile = path.join(
  os.tmpdir(),
  `mms-postgrest-${createHash('sha256').update(repoRoot).digest('hex').slice(0, 12)}.pid`,
)

export function stopAcceptanceProcesses(): { stopped: string[] } {
  let stopped: string[] = []

  // Patterns scoped to this repository path (excluding postgres)
  let patterns = [
    { name: 'MMS Web Server', pattern: `${repoRoot}.*server\.ts` },
    { name: 'MMS Worker', pattern: `${repoRoot}.*worker\.ts` },
    { name: 'MMS Sealer', pattern: `${repoRoot}.*sealer\.ts` },
  ]

  for (let { name, pattern } of patterns) {
    let pgrep = spawnSync('pgrep', ['-f', pattern], { encoding: 'utf8' })
    if (pgrep.status === 0 && pgrep.stdout.trim()) {
      let pids = pgrep.stdout.trim().split('\n').filter(Boolean)
      for (let pid of pids) {
        if (pid !== String(process.pid)) {
          spawnSync('kill', ['-15', pid])
          stopped.push(`${name} (PID ${pid})`)
        }
      }
    }
  }

  // Stop only the PostgREST daemon spawned for this repository via its PID file.
  if (fs.existsSync(pgrstPidFile)) {
    let rawPid = fs.readFileSync(pgrstPidFile, 'utf8').trim()
    if (/^\d+$/.test(rawPid) && rawPid !== String(process.pid)) {
      let comm = spawnSync('ps', ['-p', rawPid, '-o', 'comm='], { encoding: 'utf8' })
      if (comm.status === 0 && comm.stdout.trim() === 'postgrest') {
        spawnSync('kill', ['-15', rawPid])
        stopped.push(`PostgREST Daemon (PID ${rawPid})`)
      }
    }
    fs.rmSync(pgrstPidFile, { force: true })
  }

  return { stopped }
}

function main() {
  console.log('================================================================')
  console.log('Stopping MMS Acceptance Test Processes...')
  console.log('================================================================')

  let { stopped } = stopAcceptanceProcesses()

  if (stopped.length === 0) {
    console.log('No background MMS application processes were active.')
  } else {
    for (let item of stopped) {
      console.log(`  Terminated: ${item}`)
    }
  }

  console.log('Note: PostgreSQL service was NOT stopped and remains active.')
  console.log('================================================================')
}

if (process.argv[1] && process.argv[1].endsWith('testenv-stop.ts')) {
  main()
}
