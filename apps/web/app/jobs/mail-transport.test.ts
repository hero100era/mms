import assert from 'node:assert/strict'
import net from 'node:net'
import { describe, it } from 'remix/test'
import { devMailbox } from './dev-mailbox.ts'
import { createMailTransport } from './mail-transport.ts'

describe('Pluggable MailTransport (OPS-01)', () => {
  it('routes to devMailbox in non-production when MMS_MAIL_TRANSPORT is unset or dev', async () => {
    devMailbox.clear()
    let transport = createMailTransport({ NODE_ENV: 'test' })
    assert.equal(transport.kind, 'dev')
    await transport.send({
      to: 'owner@shipco.example',
      subject: 'Test Reminder',
      text: 'Survey due soon',
      payload: { request_id: 'req-1' },
    })
    assert.equal(devMailbox.getMessages().length, 1)
    assert.equal(devMailbox.getMessages()[0]?.to, 'owner@shipco.example')
  })

  it('fails closed in production when MMS_MAIL_TRANSPORT is unset', async () => {
    let prev = process.env.NODE_ENV
    process.env.NODE_ENV = 'production'
    try {
      let transport = createMailTransport({ NODE_ENV: 'production' })
      await assert.rejects(
        () =>
          transport.send({
            to: 'owner@shipco.example',
            subject: 'Prod test',
            text: 'Should reject',
            payload: {},
          }),
        /Production email transport is not configured/,
      )
    } finally {
      process.env.NODE_ENV = prev
    }
  })

  it('validates required env vars for acs, graph, and smtp', () => {
    assert.throws(
      () => createMailTransport({ MMS_MAIL_TRANSPORT: 'acs', MMS_MAIL_FROM: 'no-reply@mms.example' }),
      /MMS_ACS_ENDPOINT/,
    )
    assert.throws(
      () => createMailTransport({ MMS_MAIL_TRANSPORT: 'graph', MMS_MAIL_FROM: 'no-reply@mms.example' }),
      /MMS_GRAPH_TENANT_ID/,
    )
    assert.throws(
      () => createMailTransport({ MMS_MAIL_TRANSPORT: 'smtp', MMS_MAIL_FROM: 'no-reply@mms.example' }),
      /MMS_SMTP_HOST/,
    )
  })

  it('delivers email with MIME attachment over real SMTP protocol', async () => {
    let receivedCommands: string[] = []
    let receivedData = ''

    let server = net.createServer((socket) => {
      socket.write('220 mock-smtp.local ESMTP\r\n')
      let inData = false
      let buf = ''
      socket.on('data', (chunk) => {
        buf += chunk.toString('utf8')
        if (inData) {
          let endIdx = buf.indexOf('\r\n.\r\n')
          if (endIdx !== -1) {
            receivedData += buf.slice(0, endIdx)
            buf = buf.slice(endIdx + 5)
            inData = false
            socket.write('250 2.0.0 OK queued\r\n')
          }
          return
        }
        let idx: number
        while ((idx = buf.indexOf('\r\n')) !== -1) {
          let line = buf.slice(0, idx)
          buf = buf.slice(idx + 2)
          receivedCommands.push(line)
          if (line.startsWith('EHLO')) {
            socket.write('250-mock-smtp.local\r\n250 AUTH PLAIN\r\n')
          } else if (line.startsWith('AUTH PLAIN')) {
            socket.write('235 2.7.0 Authentication successful\r\n')
          } else if (line.startsWith('MAIL FROM:')) {
            socket.write('250 2.1.0 OK\r\n')
          } else if (line.startsWith('RCPT TO:')) {
            socket.write('250 2.1.5 OK\r\n')
          } else if (line === 'DATA') {
            inData = true
            socket.write('354 End data with <CR><LF>.<CR><LF>\r\n')
            break
          } else if (line === 'QUIT') {
            socket.write('221 2.0.0 Bye\r\n')
            socket.end()
          }
        }
      })
    })

    await new Promise<void>((res) => server.listen(0, '127.0.0.1', () => res()))
    let addr = server.address() as net.AddressInfo

    try {
      let transport = createMailTransport({
        MMS_MAIL_TRANSPORT: 'smtp',
        MMS_MAIL_FROM: 'mms-noreply@company.example',
        MMS_SMTP_HOST: '127.0.0.1',
        MMS_SMTP_PORT: String(addr.port),
        MMS_SMTP_SECURE: 'false',
        MMS_SMTP_USER: 'mms_user',
        MMS_SMTP_PASS: 'mms_pass',
      })
      assert.equal(transport.kind, 'smtp')

      await transport.send({
        to: 'captain@shipowner.example',
        subject: 'Survey Reminder',
        text: 'Annual survey window opens next week.',
        payload: {},
        attachments: [
          {
            filename: 'scope.txt',
            contentType: 'text/plain',
            content: 'Annual Hull Survey',
          },
        ],
      })

      assert.ok(receivedCommands.some((c) => c.startsWith('AUTH PLAIN ')))
      assert.ok(receivedCommands.includes('MAIL FROM:<mms-noreply@company.example>'))
      assert.ok(receivedCommands.includes('RCPT TO:<captain@shipowner.example>'))
      assert.ok(receivedData.includes('Subject: Survey Reminder'))
      assert.ok(receivedData.includes('filename="scope.txt"'))
    } finally {
      server.close()
    }
  })
})
