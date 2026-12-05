import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import { isQuarantineUpload } from './csrf-exemption.ts'

describe('isQuarantineUpload', () => {
  it('matches the declared quarantine PUT route', () => {
    assert.equal(
      isQuarantineUpload(new URL('https://mms.example/uploads/quarantine/upload-123'), 'PUT'),
      true,
    )
    assert.equal(
      isQuarantineUpload(new URL('https://mms.example/uploads/quarantine/upload-123?signature=abc'), 'put'),
      true,
    )
  })

  it('does not exempt other methods on the quarantine path', () => {
    let url = new URL('https://mms.example/uploads/quarantine/upload-123')
    for (let method of ['GET', 'POST', 'PATCH', 'DELETE']) {
      assert.equal(isQuarantineUpload(url, method), false)
    }
  })

  it('does not exempt adjacent or lookalike routes', () => {
    for (let path of [
      '/uploads/quarantine',
      '/uploads/quarantine/',
      '/uploads/quarantine/upload-123/extra',
      '/uploads/quarantine-other/upload-123',
      '/api/uploads/quarantine/upload-123',
    ]) {
      assert.equal(isQuarantineUpload(new URL(`https://mms.example${path}`), 'PUT'), false)
    }
  })
})
