import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import {
  AZURITE_DEFAULT_ACCOUNT,
  AZURITE_DEFAULT_CONTAINER,
  AZURITE_DEFAULT_ENDPOINT,
  AZURITE_DEFAULT_KEY,
  ensureAzuriteContainerAndCors,
  signAzureSharedKey,
} from './lib/azurite.ts'

describe('Azurite testenv helper', () => {
  it('signAzureSharedKey adds x-ms-date, x-ms-version, and SharedKey Authorization header', () => {
    let url = new URL(`${AZURITE_DEFAULT_ENDPOINT}/${AZURITE_DEFAULT_CONTAINER}?restype=container`)
    let headers = signAzureSharedKey({
      method: 'PUT',
      url,
      accountName: AZURITE_DEFAULT_ACCOUNT,
      accountKey: AZURITE_DEFAULT_KEY,
      headers: { 'x-ms-date': 'Fri, 01 Jan 2027 00:00:00 GMT' },
    })
    assert.equal(headers['x-ms-version'], '2021-08-06')
    assert.ok(headers['Authorization']?.startsWith(`SharedKey ${AZURITE_DEFAULT_ACCOUNT}:`))
  })

  it('ensureAzuriteContainerAndCors creates container (idempotent on 409) and sets CORS properties', async () => {
    let calls: Array<{ url: string; method: string; body?: string; auth?: string }> = []
    let mockFetch = (async (input: URL | RequestInfo, init?: RequestInit) => {
      let url = String(input)
      let headers = (init?.headers ?? {}) as Record<string, string>
      calls.push({
        url,
        method: init?.method ?? 'GET',
        body: init?.body ? Buffer.from(init.body as Uint8Array).toString('utf8') : undefined,
        auth: headers['Authorization'],
      })
      if (url.includes('restype=container')) {
        return new Response('', { status: 409 })
      }
      return new Response('', { status: 202 })
    }) as typeof fetch

    await ensureAzuriteContainerAndCors({
      endpoint: AZURITE_DEFAULT_ENDPOINT,
      container: 'mms-files',
      fetchImpl: mockFetch,
    })

    assert.equal(calls.length, 4)
    assert.equal(calls[0]!.method, 'PUT')
    assert.ok(calls[0]!.url.endsWith('/devstoreaccount1/mms-files?restype=container'))
    assert.ok(calls[0]!.auth?.startsWith('SharedKey devstoreaccount1:'))
    assert.ok(calls[1]!.url.endsWith('/devstoreaccount1/audit-worm?restype=container'))
    assert.ok(calls[2]!.url.endsWith('/devstoreaccount1/mms-ecerts?restype=container'))

    let corsCall = calls[3]!
    assert.equal(corsCall.method, 'PUT')
    assert.ok(corsCall.url.endsWith('/devstoreaccount1/?restype=service&comp=properties'))
    assert.ok(corsCall.body?.includes('<AllowedMethods>GET,HEAD,POST,PUT,DELETE,OPTIONS</AllowedMethods>'))
    assert.ok(corsCall.body?.includes('<AllowedOrigins>*</AllowedOrigins>'))
  })
})
