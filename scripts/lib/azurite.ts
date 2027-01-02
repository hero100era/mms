import * as crypto from 'node:crypto'
import * as fs from 'node:fs'
import * as path from 'node:path'
import { spawn, spawnSync } from 'node:child_process'
import { repoRoot } from '../../db/scripts/lib.ts'

export const AZURITE_DEFAULT_ACCOUNT = 'devstoreaccount1'
export const AZURITE_DEFAULT_KEY =
  'Eby8vdM02xNOcqFlqUwJPLlmEtlCDXJ1OUzFT50uSRZ6IFsuFq2UVErCz4I6tq/K1SZFPTOtr/KBHBeksoGMGw=='
export const AZURITE_DEFAULT_HOST = '127.0.0.1'
export const AZURITE_DEFAULT_PORT = 10000
export const AZURITE_DEFAULT_ENDPOINT = `http://${AZURITE_DEFAULT_HOST}:${AZURITE_DEFAULT_PORT}/${AZURITE_DEFAULT_ACCOUNT}`
export const AZURITE_DEFAULT_CONTAINER = 'mms-files'
const AZURE_STORAGE_VERSION = '2021-08-06'

export function getAzuritePidFile(): string {
  return path.join(repoRoot, '.testdata', 'azurite.pid')
}

export function getAzuriteDataDir(): string {
  return path.join(repoRoot, '.testdata', 'azurite')
}

export function getAzuriteLogFile(): string {
  return path.join(repoRoot, '.testdata', 'azurite.log')
}

export function signAzureSharedKey(params: {
  method: string
  url: URL
  accountName: string
  accountKey: string
  headers: Record<string, string>
}): Record<string, string> {
  let headers: Record<string, string> = {
    ...params.headers,
    'x-ms-date': params.headers['x-ms-date'] ?? new Date().toUTCString(),
    'x-ms-version': params.headers['x-ms-version'] ?? AZURE_STORAGE_VERSION,
  }

  let canonicalHeaders = Object.keys(headers)
    .filter((k) => k.toLowerCase().startsWith('x-ms-'))
    .sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()))
    .map((k) => `${k.toLowerCase()}:${headers[k]}`)
    .join('\n')
  if (canonicalHeaders) canonicalHeaders += '\n'

  let canonicalResource = `/${params.accountName}${params.url.pathname}`

  let grouped = new Map<string, string[]>()
  for (let [k, v] of params.url.searchParams.entries()) {
    let lower = k.toLowerCase()
    let list = grouped.get(lower)
    if (list) list.push(v)
    else grouped.set(lower, [v])
  }
  let sortedKeys = Array.from(grouped.keys()).sort((a, b) => (a < b ? -1 : a > b ? 1 : 0))
  if (sortedKeys.length > 0) {
    canonicalResource +=
      '\n' + sortedKeys.map((k) => `${k}:${grouped.get(k)!.join(',')}`).join('\n')
  }

  let contentLength = headers['Content-Length'] ?? ''
  if (contentLength === '0') contentLength = ''

  let stringToSign = [
    params.method.toUpperCase(),
    headers['Content-Encoding'] ?? '',
    headers['Content-Language'] ?? '',
    contentLength,
    headers['Content-MD5'] ?? '',
    headers['Content-Type'] ?? '',
    '',
    headers['If-Modified-Since'] ?? '',
    headers['If-Match'] ?? '',
    headers['If-None-Match'] ?? '',
    headers['If-Unmodified-Since'] ?? '',
    headers['Range'] ?? '',
    canonicalHeaders + canonicalResource,
  ].join('\n')

  let sig = crypto
    .createHmac('sha256', Buffer.from(params.accountKey, 'base64'))
    .update(stringToSign, 'utf8')
    .digest('base64')
  headers['Authorization'] = `SharedKey ${params.accountName}:${sig}`
  return headers
}

export async function probeAzurite(
  endpoint = AZURITE_DEFAULT_ENDPOINT,
  timeoutMs = 1500,
): Promise<{ alive: boolean; status: number }> {
  try {
    let controller = new AbortController()
    let timer = setTimeout(() => controller.abort(), timeoutMs)
    let res = await fetch(`${endpoint.replace(/\/$/, '')}/?comp=list`, {
      method: 'GET',
      signal: controller.signal,
    })
    clearTimeout(timer)
    // Azurite returns 403/400/200 on unsigned GET; any HTTP response proves the blob listener is up.
    return { alive: res.status > 0, status: res.status }
  } catch {
    return { alive: false, status: 0 }
  }
}

export async function ensureAzuriteContainerAndCors(options?: {
  endpoint?: string
  accountName?: string
  accountKey?: string
  container?: string
  extraContainers?: string[]
  fetchImpl?: typeof fetch
}): Promise<void> {
  let endpoint = (options?.endpoint ?? AZURITE_DEFAULT_ENDPOINT).replace(/\/$/, '')
  let accountName = options?.accountName ?? AZURITE_DEFAULT_ACCOUNT
  let accountKey = options?.accountKey ?? AZURITE_DEFAULT_KEY
  let container = options?.container ?? AZURITE_DEFAULT_CONTAINER
  let extraContainers = options?.extraContainers ?? [
    process.env.AZURE_WORM_CONTAINER || 'audit-worm',
    process.env.AZURE_ECERT_CONTAINER || 'mms-ecerts',
  ]
  let containers = Array.from(new Set([container, ...extraContainers].filter(Boolean)))
  let fetchImpl = options?.fetchImpl ?? fetch

  // 1. Create containers (idempotent: 201 Created or 409 ContainerAlreadyExists)
  for (let name of containers) {
    let containerUrl = new URL(`${endpoint}/${encodeURIComponent(name)}?restype=container`)
    let containerHeaders = signAzureSharedKey({
      method: 'PUT',
      url: containerUrl,
      accountName,
      accountKey,
      headers: {},
    })
    let containerRes = await fetchImpl(containerUrl, {
      method: 'PUT',
      headers: containerHeaders,
    })
    if (containerRes.status !== 201 && containerRes.status !== 409) {
      let body = await containerRes.text().catch(() => '')
      throw new Error(
        `Failed to create Azurite container "${name}" (HTTP ${containerRes.status}): ${body}`,
      )
    }
  }

  // 2. Configure CORS so browser direct-to-blob SAS PUT/GET uploads work from localhost/127.0.0.1
  let corsXml =
    '<?xml version="1.0" encoding="utf-8"?>' +
    '<StorageServiceProperties>' +
    '<Cors>' +
    '<CorsRule>' +
    '<AllowedOrigins>*</AllowedOrigins>' +
    '<AllowedMethods>GET,HEAD,POST,PUT,DELETE,OPTIONS</AllowedMethods>' +
    '<AllowedHeaders>*</AllowedHeaders>' +
    '<ExposedHeaders>*</ExposedHeaders>' +
    '<MaxAgeInSeconds>3600</MaxAgeInSeconds>' +
    '</CorsRule>' +
    '</Cors>' +
    '</StorageServiceProperties>'
  let bodyBuf = Buffer.from(corsXml, 'utf8')
  let propsUrl = new URL(`${endpoint}/?restype=service&comp=properties`)
  let propsHeaders = signAzureSharedKey({
    method: 'PUT',
    url: propsUrl,
    accountName,
    accountKey,
    headers: {
      'Content-Type': 'application/xml',
      'Content-Length': String(bodyBuf.byteLength),
    },
  })
  let propsRes = await fetchImpl(propsUrl, {
    method: 'PUT',
    headers: propsHeaders,
    body: bodyBuf,
  })
  if (propsRes.status !== 202 && propsRes.status !== 200) {
    let body = await propsRes.text().catch(() => '')
    throw new Error(
      `Failed to configure Azurite CORS properties (HTTP ${propsRes.status}): ${body}`,
    )
  }
}

export function isAzuriteInstalled(): boolean {
  let check = spawnSync('azurite-blob', ['--version'], { encoding: 'utf8' })
  return check.status === 0
}

export async function startAzuriteIfAvailable(options?: {
  container?: string
  port?: number
}): Promise<{
  running: boolean
  installed: boolean
  alreadyRunning: boolean
  endpoint: string
  container: string
  pid?: number
}> {
  let port = options?.port ?? AZURITE_DEFAULT_PORT
  let endpoint = `http://${AZURITE_DEFAULT_HOST}:${port}/${AZURITE_DEFAULT_ACCOUNT}`
  let container = options?.container ?? (process.env.AZURE_STORAGE_CONTAINER || AZURITE_DEFAULT_CONTAINER)

  let existing = await probeAzurite(endpoint, 1500)
  if (existing.alive) {
    await ensureAzuriteContainerAndCors({ endpoint, container })
    return { running: true, installed: true, alreadyRunning: true, endpoint, container }
  }

  if (!isAzuriteInstalled()) {
    return { running: false, installed: false, alreadyRunning: false, endpoint, container }
  }

  let dataDir = getAzuriteDataDir()
  let logPath = getAzuriteLogFile()
  fs.mkdirSync(dataDir, { recursive: true })
  fs.mkdirSync(path.dirname(logPath), { recursive: true })

  let logFd = fs.openSync(logPath, 'a')
  let proc = spawn(
    'azurite-blob',
    [
      '--silent',
      '--location',
      dataDir,
      '--blobHost',
      AZURITE_DEFAULT_HOST,
      '--blobPort',
      String(port),
      '--skipApiVersionCheck',
    ],
    {
      detached: true,
      stdio: ['ignore', logFd, logFd],
    },
  )
  fs.closeSync(logFd)
  proc.unref()

  if (proc.pid) {
    fs.writeFileSync(getAzuritePidFile(), `${proc.pid}\n`)
  }

  let ready = false
  for (let attempt = 0; attempt < 40; attempt++) {
    let p = await probeAzurite(endpoint, 500)
    if (p.alive) {
      ready = true
      break
    }
    await new Promise((r) => setTimeout(r, 250))
  }
  if (!ready) {
    let logTail = fs.existsSync(logPath)
      ? fs.readFileSync(logPath, 'utf8').slice(-2000)
      : '(no log output)'
    throw new Error(`Azurite failed to become ready at ${endpoint} within 10s:\n${logTail}`)
  }

  await ensureAzuriteContainerAndCors({ endpoint, container })
  return {
    running: true,
    installed: true,
    alreadyRunning: false,
    endpoint,
    container,
    pid: proc.pid,
  }
}

export function stopAzuriteDaemon(): string | null {
  let pidFile = getAzuritePidFile()
  if (!fs.existsSync(pidFile)) return null
  let rawPid = fs.readFileSync(pidFile, 'utf8').trim()
  let stoppedMsg: string | null = null
  if (/^\d+$/.test(rawPid) && rawPid !== String(process.pid)) {
    let comm = spawnSync('ps', ['-p', rawPid, '-o', 'args='], { encoding: 'utf8' })
    if (comm.status === 0 && comm.stdout.toLowerCase().includes('azurite')) {
      spawnSync('kill', ['-15', rawPid])
      stoppedMsg = `Azurite Blob Daemon (PID ${rawPid})`
    }
  }
  fs.rmSync(pidFile, { force: true })
  return stoppedMsg
}
