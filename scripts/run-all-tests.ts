import { spawn } from 'node:child_process'
import * as path from 'node:path'

interface SuiteSpec {
  name: string
  command: string
  args: string[]
  streamLive?: boolean
}

interface SuiteResult {
  name: string
  code: number
  durationMs: number
  output: string
}

const rootDir = path.resolve(import.meta.dirname, '..')
const npmBin = process.platform === 'win32' ? 'npm.cmd' : 'npm'
const verbose = process.env.MMS_TEST_VERBOSE === '1'
// Hide npm's `notice run ...` banner lines so test output starts with the suite header.
const childEnv = { ...process.env, npm_config_loglevel: process.env.npm_config_loglevel ?? 'error' }

const suites: SuiteSpec[] = [
  { name: '@mms/web', command: npmBin, args: ['run', 'test', '--workspace', '@mms/web'], streamLive: true },
  { name: '@mms/pgrst-client', command: npmBin, args: ['run', 'test', '--workspace', '@mms/pgrst-client'] },
  { name: '@mms/totp', command: npmBin, args: ['run', 'test', '--workspace', '@mms/totp'] },
  {
    name: 'test:scripts',
    command: process.execPath,
    args: ['--env-file-if-exists=.env', '--test', 'db/tests/*.test.ts', 'scripts/*.test.ts'],
  },
]

function runSuite(suite: SuiteSpec): Promise<SuiteResult> {
  let startedAt = Date.now()
  return new Promise((resolve) => {
    let chunks: Buffer[] = []
    let child = spawn(suite.command, suite.args, {
      cwd: rootDir,
      env: childEnv,
      stdio: suite.streamLive ? 'inherit' : ['ignore', 'pipe', 'pipe'],
    })

    if (!suite.streamLive) {
      child.stdout?.on('data', (chunk: Buffer) => chunks.push(chunk))
      child.stderr?.on('data', (chunk: Buffer) => chunks.push(chunk))
    }

    child.on('error', (err) => {
      resolve({ name: suite.name, code: 1, durationMs: Date.now() - startedAt, output: String(err) })
    })

    child.on('close', (code) => {
      resolve({
        name: suite.name,
        code: code ?? 1,
        durationMs: Date.now() - startedAt,
        output: Buffer.concat(chunks).toString('utf8'),
      })
    })
  })
}

let wallStart = Date.now()
let results = await Promise.all(suites.map(runSuite))
let totalMs = Date.now() - wallStart

for (let result of results) {
  if ((result.code !== 0 || verbose) && result.output.trim().length > 0) {
    process.stdout.write(`\n=== ${result.name} ===\n${result.output}`)
  }
}

console.log(`\n=== Test Summary (${(totalMs / 1000).toFixed(1)}s) ===`)
for (let result of results) {
  let mark = result.code === 0 ? '✓' : '✗'
  console.log(`  ${mark} ${result.name} (${(result.durationMs / 1000).toFixed(1)}s)`)
}

let failed = results.filter((r) => r.code !== 0)
if (failed.length > 0) {
  console.error(`\nFailed test suite(s): ${failed.map((f) => f.name).join(', ')}`)
  process.exit(1)
}
