import * as fs from 'node:fs'
import * as path from 'node:path'
import { spawn } from 'node:child_process'
import {
  checkPostgrestBinaryVersion,
  getPostgrestPidFile,
  parseDatabaseUrl,
  probePostgrest,
  psql,
  requireDatabaseUrl,
} from '../db/scripts/lib.ts'
import { verifyPostgresVersion } from '../db/scripts/postgres-policy.ts'
import { ensureAcceptanceKeys } from './lib/test-keys.ts'
import { startAzuriteIfAvailable } from './lib/azurite.ts'

export async function startAcceptanceEnvironment(): Promise<{ running: boolean; endpoint: string; container: string }> {
  let rawUrl = requireDatabaseUrl()
  let parsed = parseDatabaseUrl(rawUrl)
  let pgrstUrl = process.env.MMS_PGRST_URL ?? 'http://127.0.0.1:3001'

  console.log('================================================================')
  console.log('Starting MMS Acceptance Environment Processes...')
  console.log('================================================================')

  // 1. Query and verify connected PostgreSQL server version
  let check = psql(
    rawUrl,
    ['-tA', '-c', "SELECT current_setting('server_version_num') || '|' || current_setting('server_version');"],
    { allowFailure: true },
  )
  if (check.status !== 0 || !check.stdout.trim().includes('|')) {
    console.error(`ERROR: PostgreSQL unreachable at ${parsed.host}:${parsed.port}/${parsed.database}. Please ensure PostgreSQL is running.`)
    process.exit(1)
  }

  let [numStr, verStr] = check.stdout.trim().split('|')
  let serverVersionNum = Number.parseInt(numStr!, 10)
  let vCheck = verifyPostgresVersion(serverVersionNum, verStr!)
  if (!vCheck.passed) {
    console.error(vCheck.error)
    process.exit(1)
  }
  console.log(`✓ ${vCheck.detail} verified reachable on ${parsed.host}:${parsed.port}/${parsed.database}`)

  // 2. Query and verify PostgREST binary version
  let pgrstInfo = checkPostgrestBinaryVersion()
  if (!pgrstInfo.matchesBaseline) {
    console.error(`ERROR: PostgREST 16.5 or 16.6 is required by R8.6 baseline, found "${pgrstInfo.version}".`)
    process.exit(1)
  }

  // 3. Check PostgREST reachability and running version
  let pgrstProbe = await probePostgrest(pgrstUrl, 1500)
  let pgrstRunning = pgrstProbe.alive
  let runningPgrstVer = `${pgrstInfo.major}.${pgrstInfo.minor}`
  if (pgrstProbe.alive) {
    let matchHeader = pgrstProbe.serverHeader.match(/postgrest\/(\d+\.\d+)/i)
    if (matchHeader) {
      runningPgrstVer = matchHeader[1]!
      let [rMaj, rMin] = runningPgrstVer.split('.').map(Number)
      if (rMaj !== 16 || (rMin !== 5 && rMin !== 6)) {
        console.error(`ERROR: Running PostgREST server version is ${runningPgrstVer}, expected 16.5 or 16.6.`)
        process.exit(1)
      }
    }
  }

  if (pgrstRunning) {
    console.log(`✓ PostgREST ${runningPgrstVer} verified running on ${pgrstUrl}`)
  } else {
    console.log(`Starting native PostgREST ${pgrstInfo.major}.${pgrstInfo.minor} on ${pgrstUrl}...`)
    let keySet = ensureAcceptanceKeys()
    let pgrstDbUri =
      process.env.PGRST_DB_URI ??
      (process.env.LOCAL_AUTHENTICATOR_PASSWORD
        ? `postgres://authenticator:${encodeURIComponent(process.env.LOCAL_AUTHENTICATOR_PASSWORD)}@${parsed.host}:${parsed.port}/${parsed.database}`
        : `postgres://authenticator@${parsed.host}:${parsed.port}/${parsed.database}`)

    let pgrstEnv: Record<string, string> = {
      ...process.env as Record<string, string>,
      PGRST_DB_URI: pgrstDbUri,
      PGRST_DB_SCHEMAS: 'api',
      PGRST_DB_ANON_ROLE: 'web_anon',
      PGRST_SERVER_PORT: process.env.PGRST_SERVER_PORT ?? '3001',
      PGRST_JWT_AUD: 'mms-api',
      PGRST_JWT_ROLE_CLAIM_KEY: '$.role',
      PGRST_DB_PRE_REQUEST: 'private.pre_request',
      PGRST_OPENAPI_MODE: 'disabled',
    }
    if (process.env.PGRST_JWT_SECRET) {
      pgrstEnv.PGRST_JWT_SECRET = process.env.PGRST_JWT_SECRET
    } else {
      pgrstEnv.PGRST_JWT_SECRET = `@${keySet.jwksPath}`
    }
    let pgrstLogPath = path.join(path.dirname(getPostgrestPidFile()), 'postgrest.log')
    let pgrstLogFd = fs.openSync(pgrstLogPath, 'a')
    let pgrstProc = spawn('postgrest', [], {
      env: pgrstEnv,
      detached: true,
      stdio: ['ignore', pgrstLogFd, pgrstLogFd],
    })
    fs.closeSync(pgrstLogFd)
    pgrstProc.unref()
    if (pgrstProc.pid) {
      fs.writeFileSync(getPostgrestPidFile(), `${pgrstProc.pid}\n`)
    }
    let ready = false
    for (let attempt = 0; attempt < 40; attempt++) {
      if (await probePostgrest(pgrstUrl)) {
        ready = true
        break
      }
      await new Promise((r) => setTimeout(r, 250))
    }
    if (!ready) {
      let logTail = fs.existsSync(pgrstLogPath)
        ? fs.readFileSync(pgrstLogPath, 'utf8').slice(-2000)
        : '(no log output)'
      throw new Error(`PostgREST failed to become ready at ${pgrstUrl} within 10s:\n${logTail}`)
    }
    console.log(`✓ Native PostgREST ${pgrstInfo.major}.${pgrstInfo.minor} ready at ${pgrstUrl} (PID ${pgrstProc.pid})`)
  }

  // 4. Start Azurite local blob storage if installed (npm install -g azurite)
  let azurite = await startAzuriteIfAvailable()
  if (azurite.running) {
    if (azurite.alreadyRunning) {
      console.log(`✓ Azurite Blob Storage verified running at ${azurite.endpoint} (container "${azurite.container}" + CORS ready)`)
    } else {
      console.log(`✓ Azurite Blob Storage started at ${azurite.endpoint} (PID ${azurite.pid}, container "${azurite.container}" + CORS ready)`)
    }
  } else {
    console.log('ℹ Azurite (azurite-blob) not found on PATH; uploads will fall back to in-memory storage. Install with: npm install -g azurite')
  }

  console.log('----------------------------------------------------------------')
  console.log('Ready to start application server! You can run:')
  console.log('  npm run dev          # Start MMS Web server')
  console.log('  npm run start:worker # Start separate worker process')
  console.log('  npm run start:sealer # Start separate audit sealer process')
  console.log('================================================================')
  return { running: azurite.running, endpoint: azurite.endpoint, container: azurite.container }
}

if (process.argv[1] && process.argv[1].endsWith('testenv-start.ts')) {
  startAcceptanceEnvironment().catch((err) => {
    console.error('Failed to start test environment:', err.message)
    process.exit(1)
  })
}
