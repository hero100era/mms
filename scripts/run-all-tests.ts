import { spawn } from 'node:child_process'
import * as path from 'node:path'

interface SuiteSpec {
  name: string
  command: string
  args: string[]
  streamLive?: boolean
}

const rootDir = path.resolve(import.meta.dirname, '..')
const npmBin = process.platform === 'win32' ? 'npm.cmd' : 'npm'

const suites: SuiteSpec[] = [
  { name: '@mms/web', command: npmBin, args: ['run', 'test', '--workspace', '@mms/web'], streamLive: true },
  { name: '@mms/pgrst-client', command: npmBin, args: ['run', 'test', '--workspace', '@mms/pgrst-client'] },
  { name: '@mms/totp', command: npmBin, args: ['run', 'test', '--workspace', '@mms/totp'] },
  { name: 'test:scripts', command: npmBin, args: ['run', 'test:scripts'] },
]

function runSuite(suite: SuiteSpec): Promise<{ name: string; code: number; output: string }> {
  return new Promise((resolve) => {
    let chunks: Buffer[] = []
    let child = spawn(suite.command, suite.args, {
      cwd: rootDir,
      env: process.env,
      stdio: suite.streamLive ? 'inherit' : ['ignore', 'pipe', 'pipe'],
    })

    if (!suite.streamLive) {
      child.stdout?.on('data', (chunk: Buffer) => chunks.push(chunk))
      child.stderr?.on('data', (chunk: Buffer) => chunks.push(chunk))
    }

    child.on('error', (err) => {
      resolve({ name: suite.name, code: 1, output: String(err) })
    })

    child.on('close', (code) => {
      resolve({
        name: suite.name,
        code: code ?? 1,
        output: Buffer.concat(chunks).toString('utf8'),
      })
    })
  })
}

let results = await Promise.all(suites.map(runSuite))

for (let result of results) {
  if (result.output.trim().length > 0) {
    process.stdout.write(`\n=== ${result.name} ===\n${result.output}`)
  }
}

let failed = results.filter((r) => r.code !== 0)
if (failed.length > 0) {
  console.error(`\nFailed test suite(s): ${failed.map((f) => f.name).join(', ')}`)
  process.exit(1)
}
