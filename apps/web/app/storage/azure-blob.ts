import { isProductionEnv } from '../env.ts'
import * as crypto from 'node:crypto'
import type { FileLike, FileStorage, ListOptions, ListResult } from 'remix/file-storage'
import { UploadTooLargeError } from './config.ts'

export interface AzureBlobOptions {
  accountName: string
  accountKey: string
  endpoint: string
  container: string
  fetch?: typeof fetch
}

export interface SasUrlOptions {
  container?: string
  blobName: string
  expiresInMinutes?: number
  permissions?: 'c' | 'w' | 'cw' | 'r'
}

const AZURE_STORAGE_VERSION = '2021-08-06'
const REQUEST_TIMEOUT_MS = 30_000
const TRANSFER_TIMEOUT_MS = (() => {
  let raw = Number(process.env.MMS_AZURE_TRANSFER_TIMEOUT_MS)
  return Number.isFinite(raw) && raw > 0 ? Math.floor(raw) : 300_000
})()

async function fetchWithHeadersTimeout(
  fetchImpl: typeof fetch,
  url: string,
  init: RequestInit,
  headersTimeoutMs = REQUEST_TIMEOUT_MS,
): Promise<Response> {
  let controller = new AbortController()
  let timer = setTimeout(() => controller.abort(new Error(`AzureBlob headers timeout after ${headersTimeoutMs}ms`)), headersTimeoutMs)
  timer.unref()
  try {
    let res = await fetchImpl(url, { ...init, signal: controller.signal })
    clearTimeout(timer)
    return res
  } catch (err) {
    clearTimeout(timer)
    throw err
  }
}

export function assertValidStorageKey(key: string, label = 'storage key'): string {
  if (!key || key.startsWith('/') || key.includes('\\') || key.includes('?') || key.includes('#') || /[\x00-\x1f\x7f]/.test(key)) {
    throw new Error(`Invalid ${label}`)
  }
  let segments = key.split('/')
  if (segments.some((s) => s === '' || s === '.' || s === '..')) {
    throw new Error(`Invalid ${label}: empty or path traversal segment`)
  }
  return key
}

function unescapeXmlEntities(value: string): string {
  return value
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&')
}

/**
 * Generates an Azure Blob Shared Access Signature (SAS) token.
 */
export function generateBlobSasToken(
  options: {
    accountName: string
    accountKey: string
    container: string
    blobName: string
    permissions: string
    startsOn?: Date
    expiresOn: Date
    protocol?: 'https' | 'https,http'
    rscd?: string
    rsct?: string
  },
): { token: string; urlQuery: string } {
  assertValidStorageKey(options.container, 'container')
  if (options.container.includes('/')) {
    throw new Error('Invalid container: must not contain path separators')
  }
  assertValidStorageKey(options.blobName, 'blobName')
  let startsOn = options.startsOn ?? new Date(Date.now() - 5 * 60 * 1000)
  let st = startsOn.toISOString().replace(/\.\d{3}Z$/, 'Z')
  let se = options.expiresOn.toISOString().replace(/\.\d{3}Z$/, 'Z')
  let sp = options.permissions
  let sr = 'b'
  let sv = AZURE_STORAGE_VERSION
  let spr = options.protocol ?? (process.env.AZURITE_ENABLED === '1' && !isProductionEnv() ? 'https,http' : 'https')
  let rscd = options.rscd ?? ''
  let rsct = options.rsct ?? ''
  let canonicalResource = `/blob/${options.accountName}/${options.container}/${options.blobName}`

  // Azure Storage 2020-10-02+ StringToSign format for Blob SAS:
  // signedPermissions + "\n" +
  // signedStart + "\n" +
  // signedExpiry + "\n" +
  // canonicalizedResource + "\n" +
  // signedIdentifier + "\n" +
  // signedIP + "\n" +
  // signedProtocol + "\n" +
  // signedVersion + "\n" +
  // signedResource + "\n" +
  // signedSnapshotTime + "\n" +
  // signedEncryptionScope + "\n" +
  // rscc + "\n" +
  // rscd + "\n" +
  // rsce + "\n" +
  // rscl + "\n" +
  // rsct
  let stringToSign = [
    sp,
    st,
    se,
    canonicalResource,
    '', // signedIdentifier
    '', // signedIP
    spr,
    sv,
    sr,
    '', // signedSnapshotTime
    '', // signedEncryptionScope
    '', // rscc
    rscd,
    '', // rsce
    '', // rscl
    rsct,
  ].join('\n')

  let keyBuffer = Buffer.from(options.accountKey, 'base64')
  let sig = crypto.createHmac('sha256', keyBuffer).update(stringToSign, 'utf8').digest('base64')

  let params = new URLSearchParams({
    sv,
    sr,
    sp,
    st,
    se,
    spr,
    sig,
  })
  if (rscd) params.set('rscd', rscd)
  if (rsct) params.set('rsct', rsct)

  let urlQuery = params.toString()
  return { token: urlQuery, urlQuery }
}

/**
 * Creates a FileStorage adapter backed by Azure Blob Storage / Azurite using native Web APIs.
 */
export function createAzureBlobFileStorage(options: AzureBlobOptions): FileStorage<File> & {
  get(key: string, maxBytes?: number): Promise<File | null>
  getStream(
    key: string,
    maxBytes?: number,
  ): Promise<{ stream: ReadableStream<Uint8Array>; fileName: string; mimeType: string; size: number } | null>
  set(key: string, file: FileLike, options?: { ifNoneMatch?: boolean }): Promise<void>
  generateWriteOnlySasUrl(sasOptions: SasUrlOptions): { url: string; expiresAt: Date }
  generateReadOnlySasUrl(sasOptions: SasUrlOptions): { url: string; expiresAt: Date }
} {
  let customFetch = options.fetch ?? fetch
  let endpoint = options.endpoint.replace(/\/$/, '')
  let container = options.container
  let keyBuffer = Buffer.from(options.accountKey, 'base64')

  function getBlobUrl(key: string, containerName = container): string {
    let cleanKey = assertValidStorageKey(key.replace(/^\//, ''))
    let cleanContainer = assertValidStorageKey(containerName, 'container')
    let encodedKey = cleanKey.split('/').map((seg) => encodeURIComponent(seg)).join('/')
    return `${endpoint}/${encodeURIComponent(cleanContainer)}/${encodedKey}`
  }

  function signRequest(
    method: string,
    url: URL,
    headers: Record<string, string>,
  ): Record<string, string> {
    let now = new Date().toUTCString()
    headers['x-ms-date'] = now
    headers['x-ms-version'] = AZURE_STORAGE_VERSION

    let canonicalHeaders = Object.keys(headers)
      .filter((k) => k.toLowerCase().startsWith('x-ms-'))
      .sort((a, b) => {
        let la = a.toLowerCase()
        let lb = b.toLowerCase()
        return la < lb ? -1 : la > lb ? 1 : 0
      })
      .map((k) => `${k.toLowerCase()}:${headers[k]}`)
      .join('\n')
    if (canonicalHeaders) canonicalHeaders += '\n'

    let endpointPath = new URL(options.endpoint).pathname.replace(/\/+$/, '')
    let hasAccountPrefix =
      endpointPath === `/${options.accountName}` || endpointPath.startsWith(`/${options.accountName}/`)
    let pathPart = url.pathname
    let canonicalResource = hasAccountPrefix ? pathPart : `/${options.accountName}${pathPart}`

    let grouped = new Map<string, string[]>()
    for (let [k, v] of url.searchParams.entries()) {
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

    let stringToSign = [
      method.toUpperCase(),
      headers['Content-Encoding'] ?? '',
      headers['Content-Language'] ?? '',
      headers['Content-Length'] ?? '',
      headers['Content-MD5'] ?? '',
      headers['Content-Type'] ?? '',
      '', // Date is blank because x-ms-date is present
      headers['If-Modified-Since'] ?? '',
      headers['If-Match'] ?? '',
      headers['If-None-Match'] ?? '',
      headers['If-Unmodified-Since'] ?? '',
      headers['Range'] ?? '',
      canonicalHeaders + canonicalResource,
    ].join('\n')

    let sig = crypto.createHmac('sha256', keyBuffer).update(stringToSign, 'utf8').digest('base64')
    headers['Authorization'] = `SharedKey ${options.accountName}:${sig}`
    return headers
  }

  return {
    async get(key: string, maxBytes: number = 100 * 1024 * 1024): Promise<File | null> {
      let url = new URL(getBlobUrl(key))
      let headers: Record<string, string> = {}
      signRequest('GET', url, headers)

      let res = await fetchWithHeadersTimeout(customFetch, url.toString(), {
        method: 'GET',
        headers,
      })
      if (res.status === 404) {
        await res.body?.cancel().catch(() => {})
        return null
      }
      if (!res.ok) {
        await res.body?.cancel().catch(() => {})
        throw new Error(`AzureBlob.get failed: ${res.status} ${res.statusText}`)
      }

      let contentLengthHeader = res.headers.get('content-length')
      if (contentLengthHeader) {
        let declared = Number.parseInt(contentLengthHeader, 10)
        if (Number.isFinite(declared) && declared > maxBytes) {
          await res.body?.cancel().catch(() => {})
          throw new UploadTooLargeError(`AzureBlob.get payload exceeds maximum size: ${declared} > ${maxBytes}`)
        }
      }

      let chunks: Uint8Array<ArrayBuffer>[] = []
      let total = 0
      if (res.body) {
        for await (let chunk of res.body as AsyncIterable<Uint8Array>) {
          let bytes = chunk instanceof Uint8Array ? chunk : new Uint8Array(chunk)
          total += bytes.byteLength
          if (total > maxBytes) {
            await res.body.cancel().catch(() => {})
            throw new UploadTooLargeError(`AzureBlob.get payload exceeds maximum size: ${total} > ${maxBytes}`)
          }
          chunks.push(bytes.buffer instanceof ArrayBuffer ? (bytes as Uint8Array<ArrayBuffer>) : new Uint8Array(bytes))
        }
      } else {
        let ab = await res.arrayBuffer()
        if (ab.byteLength > maxBytes) {
          throw new UploadTooLargeError(`AzureBlob.get payload exceeds maximum size: ${ab.byteLength} > ${maxBytes}`)
        }
        chunks.push(new Uint8Array(ab))
      }

      let contentType = res.headers.get('content-type') || 'application/octet-stream'
      let fileName = key.split('/').pop() || 'file'
      return new File(chunks, fileName, { type: contentType })
    },

    async getStream(
      key: string,
      maxBytes: number = 100 * 1024 * 1024,
    ): Promise<{ stream: ReadableStream<Uint8Array>; fileName: string; mimeType: string; size: number } | null> {
      let url = new URL(getBlobUrl(key))
      let headers: Record<string, string> = {}
      signRequest('GET', url, headers)

      let res = await fetchWithHeadersTimeout(customFetch, url.toString(), {
        method: 'GET',
        headers,
      })
      if (res.status === 404) {
        await res.body?.cancel().catch(() => {})
        return null
      }
      if (!res.ok) {
        await res.body?.cancel().catch(() => {})
        throw new Error(`AzureBlob.getStream failed: ${res.status} ${res.statusText}`)
      }

      let contentLengthHeader = res.headers.get('content-length')
      let declaredSize = contentLengthHeader ? Number.parseInt(contentLengthHeader, 10) : 0
      if (Number.isFinite(declaredSize) && declaredSize > maxBytes) {
        await res.body?.cancel().catch(() => {})
        throw new UploadTooLargeError(`AzureBlob.getStream payload exceeds maximum size: ${declaredSize} > ${maxBytes}`)
      }

      let mimeType = res.headers.get('content-type') || 'application/octet-stream'
      let fileName = key.split('/').pop() || 'file'

      if (!res.body) {
        let ab = await res.arrayBuffer()
        if (ab.byteLength > maxBytes) {
          throw new UploadTooLargeError(`AzureBlob.getStream payload exceeds maximum size: ${ab.byteLength} > ${maxBytes}`)
        }
        let bytes = new Uint8Array(ab)
        let stream = new ReadableStream<Uint8Array>({
          start(controller) {
            if (bytes.byteLength > 0) controller.enqueue(bytes)
            controller.close()
          },
        })
        return { stream, fileName, mimeType, size: bytes.byteLength }
      }

      let total = 0
      let guard = new TransformStream<Uint8Array, Uint8Array>({
        transform(chunk, controller) {
          let bytes = chunk instanceof Uint8Array ? chunk : new Uint8Array(chunk)
          total += bytes.byteLength
          if (total > maxBytes) {
            controller.error(
              new UploadTooLargeError(`AzureBlob.getStream payload exceeds maximum size: ${total} > ${maxBytes}`),
            )
            return
          }
          controller.enqueue(bytes)
        },
      })

      return {
        stream: (res.body as ReadableStream<Uint8Array>).pipeThrough(guard),
        fileName,
        mimeType,
        size: Number.isFinite(declaredSize) && declaredSize >= 0 ? declaredSize : 0,
      }
    },

    async has(key: string): Promise<boolean> {
      let url = new URL(getBlobUrl(key))
      let headers: Record<string, string> = {}
      signRequest('HEAD', url, headers)

      let res = await customFetch(url.toString(), {
        method: 'HEAD',
        headers,
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      })
      await res.body?.cancel().catch(() => {})
      if (res.status === 404) return false
      if (!res.ok) {
        throw new Error(`AzureBlob.has failed: ${res.status} ${res.statusText}`)
      }
      return true
    },

    async set(key: string, file: FileLike, options?: { ifNoneMatch?: boolean }): Promise<void> {
      let url = new URL(getBlobUrl(key))
      let headers: Record<string, string> = {
        'x-ms-blob-type': 'BlockBlob',
        'Content-Type': file.type || 'application/octet-stream',
        ...(options?.ifNoneMatch ? { 'If-None-Match': '*' } : {}),
      }
      let body: BodyInit
      let streamable = file as Blob & { stream?: () => ReadableStream<Uint8Array> }
      let streamAvailable = typeof streamable.stream === 'function' && typeof file.size === 'number'
      if (streamAvailable && streamable.stream) {
        headers['Content-Length'] = String(file.size)
        body = streamable.stream()
      } else {
        let buffer = Buffer.from(await file.arrayBuffer())
        headers['Content-Length'] = String(buffer.byteLength)
        body = new Uint8Array(buffer)
      }
      signRequest('PUT', url, headers)

      let res = await customFetch(url.toString(), {
        method: 'PUT',
        headers,
        body,
        signal: AbortSignal.timeout(TRANSFER_TIMEOUT_MS),
        ...(streamAvailable ? { duplex: 'half' as const } : {}),
      })
      if (!res.ok) {
        await res.body?.cancel().catch(() => {})
        let err = new Error(`AzureBlob.set failed: ${res.status} ${res.statusText}`) as Error & { status?: number }
        err.status = res.status
        throw err
      }
      await res.body?.cancel().catch(() => {})
    },

    async put(key: string, file: FileLike): Promise<File> {
      await this.set(key, file)
      let stored = await this.get(key)
      if (!stored) throw new Error(`AzureBlob.put failed: could not retrieve stored file`)
      return stored
    },

    async remove(key: string): Promise<void> {
      let url = new URL(getBlobUrl(key))
      let headers: Record<string, string> = {}
      signRequest('DELETE', url, headers)

      let res = await customFetch(url.toString(), {
        method: 'DELETE',
        headers,
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      })
      await res.body?.cancel().catch(() => {})
      if (!res.ok && res.status !== 404) {
        throw new Error(`AzureBlob.remove failed: ${res.status} ${res.statusText}`)
      }
    },

    async list<T extends ListOptions>(options?: T): Promise<ListResult<T>> {
      let url = new URL(`${endpoint}/${encodeURIComponent(container)}?restype=container&comp=list`)
      if (options?.prefix) {
        url.searchParams.set('prefix', assertValidStorageKey(options.prefix, 'list prefix'))
      }
      if (options?.limit) url.searchParams.set('maxresults', String(options.limit))
      if (options?.cursor) url.searchParams.set('marker', options.cursor)

      let headers: Record<string, string> = {}
      signRequest('GET', url, headers)

      let res = await fetchWithHeadersTimeout(customFetch, url.toString(), {
        method: 'GET',
        headers,
      })
      if (!res.ok) {
        await res.body?.cancel().catch(() => {})
        throw new Error(`AzureBlob.list failed: ${res.status} ${res.statusText}`)
      }

      let xml = await res.text()
      let files: any[] = []
      let blobRegex = /<Blob>([\s\S]*?)<\/Blob>/g
      let match: RegExpExecArray | null

      while ((match = blobRegex.exec(xml)) !== null) {
        let blobXml = match[1]
        let nameMatch = /<Name>([\s\S]*?)<\/Name>/.exec(blobXml)
        if (!nameMatch) continue
        let key = unescapeXmlEntities(nameMatch[1])

        if (options?.includeMetadata) {
          let lengthMatch = /<Content-Length>(\d+)<\/Content-Length>/.exec(blobXml)
          let typeMatch = /<Content-Type>([\s\S]*?)<\/Content-Type>/.exec(blobXml)
          let modifiedMatch = /<Last-Modified>([\s\S]*?)<\/Last-Modified>/.exec(blobXml)

          files.push({
            key,
            name: key.split('/').pop() || key,
            size: lengthMatch ? parseInt(lengthMatch[1], 10) : 0,
            type: typeMatch ? unescapeXmlEntities(typeMatch[1]) : 'application/octet-stream',
            lastModified: modifiedMatch ? new Date(modifiedMatch[1]).getTime() : Date.now(),
          })
        } else {
          files.push({ key })
        }
      }

      let nextMarkerMatch = /<NextMarker>([\s\S]*?)<\/NextMarker>/.exec(xml)
      let cursor = nextMarkerMatch && nextMarkerMatch[1] ? unescapeXmlEntities(nextMarkerMatch[1]) : undefined

      return { files, cursor } as ListResult<T>
    },

    generateWriteOnlySasUrl(sasOptions: SasUrlOptions): { url: string; expiresAt: Date } {
      let perms = sasOptions.permissions ?? 'c'
      if (perms !== 'c' && perms !== 'w' && perms !== 'cw') {
        throw new Error(`Invalid write-only SAS permissions: ${perms}`)
      }
      return buildSasUrl(sasOptions, perms)
    },

    generateReadOnlySasUrl(sasOptions: SasUrlOptions): { url: string; expiresAt: Date } {
      let fileName = (sasOptions.blobName.split('/').pop() || 'file').replace(/["\\;\r\n]/g, '_')
      return buildSasUrl(sasOptions, 'r', {
        rscd: `attachment; filename="${fileName}"`,
        rsct: 'application/octet-stream',
      })
    },
  }

  function buildSasUrl(
    sasOptions: SasUrlOptions,
    permissions: 'c' | 'w' | 'cw' | 'r',
    extra: { rscd?: string; rsct?: string } = {},
  ): { url: string; expiresAt: Date } {
    let targetContainer = sasOptions.container ?? container
    let expiresInMinutes = sasOptions.expiresInMinutes ?? 15
    let expiresOn = new Date(Date.now() + expiresInMinutes * 60 * 1000)
    let { urlQuery } = generateBlobSasToken({
      accountName: options.accountName,
      accountKey: options.accountKey,
      container: targetContainer,
      blobName: sasOptions.blobName,
      permissions,
      expiresOn,
      ...extra,
    })
    let baseUrl = getBlobUrl(sasOptions.blobName, targetContainer)
    return {
      url: `${baseUrl}?${urlQuery}`,
      expiresAt: expiresOn,
    }
  }
}
