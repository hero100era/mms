import crypto from 'node:crypto'
import net from 'node:net'
import tls from 'node:tls'
import { isProductionEnv } from '../env.ts'
import { devMailbox, type MailAttachment } from './dev-mailbox.ts'

export type MailTransportKind = 'dev' | 'smtp' | 'acs' | 'graph'

export type OutboundEmail = {
  to: string
  subject: string
  text: string
  html?: string
  payload: Record<string, unknown>
  attachments?: MailAttachment[]
}

export interface MailTransport {
  readonly kind: MailTransportKind
  send(message: OutboundEmail, signal?: AbortSignal): Promise<void>
}

export function getPublicAppUrl(): string {
  return (process.env.MMS_APP_PUBLIC_URL ?? '').replace(/\/+$/, '')
}

export function buildAbsoluteUrl(path: string): string {
  let base = getPublicAppUrl()
  return base ? `${base}${path}` : path
}

function sanitizeHeaderValue(value: string): string {
  return value.replace(/[\r\n]+/g, ' ').trim()
}

function formatMimeMessage(from: string, msg: OutboundEmail): string {
  let safeFrom = sanitizeHeaderValue(from)
  let safeTo = sanitizeHeaderValue(msg.to)
  let safeSubject = sanitizeHeaderValue(msg.subject)
  let dateHeader = new Date().toUTCString()
  let messageId = `<${crypto.randomUUID()}@${safeFrom.split('@')[1] ?? 'mms.local'}>`
  let headers = [
    `From: ${safeFrom}`,
    `To: ${safeTo}`,
    `Subject: ${safeSubject}`,
    `Date: ${dateHeader}`,
    `Message-ID: ${messageId}`,
    'MIME-Version: 1.0',
  ]

  let attachments = msg.attachments ?? []
  if (attachments.length === 0 && !msg.html) {
    return [
      ...headers,
      'Content-Type: text/plain; charset=UTF-8',
      'Content-Transfer-Encoding: 8bit',
      '',
      msg.text.replace(/\r?\n/g, '\r\n'),
      '',
    ].join('\r\n')
  }

  let boundary = `----mms_${crypto.randomBytes(12).toString('hex')}`
  let parts: string[] = [
    ...headers,
    `Content-Type: multipart/mixed; boundary="${boundary}"`,
    '',
    `--${boundary}`,
    'Content-Type: text/plain; charset=UTF-8',
    'Content-Transfer-Encoding: 8bit',
    '',
    msg.text.replace(/\r?\n/g, '\r\n'),
  ]

  if (msg.html) {
    parts.push(
      `--${boundary}`,
      'Content-Type: text/html; charset=UTF-8',
      'Content-Transfer-Encoding: 8bit',
      '',
      msg.html.replace(/\r?\n/g, '\r\n'),
    )
  }

  for (let att of attachments) {
    let safeName = sanitizeHeaderValue(att.filename).replace(/"/g, '')
    let safeType = sanitizeHeaderValue(att.contentType || 'application/octet-stream')
    let b64 = Buffer.from(att.content, 'utf8').toString('base64').replace(/.{1,76}/g, '$&\r\n').trim()
    parts.push(
      `--${boundary}`,
      `Content-Type: ${safeType}; name="${safeName}"`,
      `Content-Disposition: attachment; filename="${safeName}"`,
      'Content-Transfer-Encoding: base64',
      '',
      b64,
    )
  }

  parts.push(`--${boundary}--`, '')
  return parts.join('\r\n')
}

class DevMailTransport implements MailTransport {
  readonly kind: MailTransportKind = 'dev'
  async send(message: OutboundEmail): Promise<void> {
    if (isProductionEnv()) {
      throw new Error(
        'Production email transport is not configured (set MMS_MAIL_TRANSPORT=acs|graph|smtp); refusing to send to devMailbox',
      )
    }
    devMailbox.send({
      to: message.to,
      subject: message.subject,
      payload: message.payload,
      attachments: message.attachments,
    })
  }
}

export interface SmtpConfig {
  host: string
  port: number
  secure: boolean
  user?: string
  pass?: string
  from: string
  ehloHost?: string
  timeoutMs?: number
}

class SmtpMailTransport implements MailTransport {
  readonly kind: MailTransportKind = 'smtp'
  private readonly cfg: SmtpConfig

  constructor(cfg: SmtpConfig) {
    this.cfg = cfg
  }

  async send(message: OutboundEmail, signal?: AbortSignal): Promise<void> {
    let raw = formatMimeMessage(this.cfg.from, message)
    // Dot-stuff lines beginning with '.' per RFC 5321 §4.5.2
    let stuffed = raw.replace(/(^|\r\n)\./g, '$1..')

    await new Promise<void>((resolve, reject) => {
      let timeoutMs = this.cfg.timeoutMs ?? 15_000
      let socket: net.Socket | tls.TLSSocket = this.cfg.secure
        ? tls.connect({ host: this.cfg.host, port: this.cfg.port, servername: this.cfg.host })
        : net.createConnection({ host: this.cfg.host, port: this.cfg.port })

      let settled = false
      const done = (err?: Error) => {
        if (settled) return
        settled = true
        socket.destroy()
        if (err) reject(err)
        else resolve()
      }

      socket.setTimeout(timeoutMs, () => done(new Error(`smtp_timeout: ${this.cfg.host}:${this.cfg.port}`)))
      socket.once('error', (err) => done(err))

      if (signal) {
        if (signal.aborted) {
          done(new Error('smtp_aborted'))
          return
        }
        signal.addEventListener('abort', () => done(new Error('smtp_aborted')), { once: true })
      }

      let buffer = ''
      let lineQueue: string[] = []
      let lineWaiters: Array<(line: string) => void> = []

      const onData = (chunk: Buffer) => {
        buffer += chunk.toString('utf8')
        let idx: number
        while ((idx = buffer.indexOf('\r\n')) !== -1) {
          let line = buffer.slice(0, idx)
          buffer = buffer.slice(idx + 2)
          let waiter = lineWaiters.shift()
          if (waiter) waiter(line)
          else lineQueue.push(line)
        }
      }

      const attachReader = (s: net.Socket | tls.TLSSocket) => {
        s.on('data', onData)
      }
      attachReader(socket)

      const readResponse = async (): Promise<{ code: number; lines: string[] }> => {
        let lines: string[] = []
        while (true) {
          let line =
            lineQueue.length > 0
              ? (lineQueue.shift() as string)
              : await new Promise<string>((res) => lineWaiters.push(res))
          lines.push(line)
          if (line.length >= 4 && line[3] === ' ') {
            return { code: Number(line.slice(0, 3)), lines }
          }
          if (line.length === 3) {
            return { code: Number(line), lines }
          }
        }
      }

      const sendCmd = async (cmd: string, expectedCodes: number[]): Promise<{ code: number; lines: string[] }> => {
        socket.write(`${cmd}\r\n`)
        let resp = await readResponse()
        if (!expectedCodes.includes(resp.code)) {
          throw new Error(`smtp_error_${resp.code}: ${resp.lines.join(' | ')}`)
        }
        return resp
      }

      void (async () => {
        try {
          let greeting = await readResponse()
          if (greeting.code !== 220) {
            throw new Error(`smtp_greeting_error_${greeting.code}: ${greeting.lines.join(' | ')}`)
          }
          let ehlo = this.cfg.ehloHost ?? 'mms.local'
          let ehloResp = await sendCmd(`EHLO ${ehlo}`, [250])

          // Upgrade via STARTTLS if server advertises it and not already TLS
          if (!this.cfg.secure && ehloResp.lines.some((l) => l.toUpperCase().includes('STARTTLS'))) {
            await sendCmd('STARTTLS', [220])
            socket.off('data', onData)
            socket = tls.connect({ socket, servername: this.cfg.host })
            socket.setTimeout(timeoutMs, () => done(new Error('smtp_tls_timeout')))
            socket.once('error', (err) => done(err))
            attachReader(socket)
            await sendCmd(`EHLO ${ehlo}`, [250])
          }

          if (this.cfg.user && this.cfg.pass) {
            let token = Buffer.from(`\0${this.cfg.user}\0${this.cfg.pass}`, 'utf8').toString('base64')
            await sendCmd(`AUTH PLAIN ${token}`, [235])
          }

          let fromAddr = sanitizeHeaderValue(this.cfg.from)
          let toAddr = sanitizeHeaderValue(message.to)
          await sendCmd(`MAIL FROM:<${fromAddr}>`, [250])
          await sendCmd(`RCPT TO:<${toAddr}>`, [250, 251])
          await sendCmd('DATA', [354])
          socket.write(`${stuffed}\r\n.\r\n`)
          let dataResp = await readResponse()
          if (dataResp.code !== 250) {
            throw new Error(`smtp_data_error_${dataResp.code}: ${dataResp.lines.join(' | ')}`)
          }
          await sendCmd('QUIT', [221]).catch(() => {})
          done()
        } catch (err) {
          done(err instanceof Error ? err : new Error(String(err)))
        }
      })()
    })
  }
}

export interface AcsEmailConfig {
  endpoint: string
  accessKey: string
  from: string
}

/**
 * Azure Communication Services Email REST API (api-version=2023-03-31).
 * Recommended for 8,000+ employee enterprise deployments sending both
 * internal staff and external shipowner/client notifications without M365 mailbox throttling.
 */
class AcsMailTransport implements MailTransport {
  readonly kind: MailTransportKind = 'acs'
  private readonly cfg: AcsEmailConfig

  constructor(cfg: AcsEmailConfig) {
    this.cfg = cfg
  }

  async send(message: OutboundEmail, signal?: AbortSignal): Promise<void> {
    let base = this.cfg.endpoint.replace(/\/+$/, '')
    let url = new URL(`${base}/emails:send?api-version=2023-03-31`)
    let bodyObj: Record<string, unknown> = {
      senderAddress: this.cfg.from,
      content: {
        subject: sanitizeHeaderValue(message.subject),
        plainText: message.text,
        ...(message.html ? { html: message.html } : {}),
      },
      recipients: {
        to: [{ address: sanitizeHeaderValue(message.to) }],
      },
    }
    if (message.attachments && message.attachments.length > 0) {
      bodyObj.attachments = message.attachments.map((att) => ({
        name: sanitizeHeaderValue(att.filename),
        contentType: sanitizeHeaderValue(att.contentType || 'application/octet-stream'),
        contentInBase64: Buffer.from(att.content, 'utf8').toString('base64'),
      }))
    }
    let bodyStr = JSON.stringify(bodyObj)
    let dateHeader = new Date().toUTCString()
    let contentHash = crypto.createHash('sha256').update(bodyStr, 'utf8').digest('base64')
    let stringToSign = `POST\n${url.pathname}${url.search}\n${dateHeader};${url.host};${contentHash}`
    let signature = crypto
      .createHmac('sha256', Buffer.from(this.cfg.accessKey, 'base64'))
      .update(stringToSign, 'utf8')
      .digest('base64')

    let res = await fetch(url, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-ms-date': dateHeader,
        'x-ms-content-sha256': contentHash,
        Authorization: `HMAC-SHA256 SignedHeaders=x-ms-date;host;x-ms-content-sha256&Signature=${signature}`,
      },
      body: bodyStr,
      signal,
    })
    if (!res.ok) {
      let detail = await res.text().catch(() => '')
      throw new Error(`acs_email_error_${res.status}: ${detail.slice(0, 300)}`)
    }
  }
}

export interface GraphMailConfig {
  tenantId: string
  clientId: string
  clientSecret: string
  from: string
}

/**
 * Microsoft Graph sendMail (/v1.0/users/{from}/sendMail) using Entra client-credentials OAuth2.
 */
class GraphMailTransport implements MailTransport {
  readonly kind: MailTransportKind = 'graph'
  private readonly cfg: GraphMailConfig
  private cachedToken: { token: string; expiresAt: number } | null = null

  constructor(cfg: GraphMailConfig) {
    this.cfg = cfg
  }

  private async getAccessToken(signal?: AbortSignal): Promise<string> {
    if (this.cachedToken && Date.now() < this.cachedToken.expiresAt - 60_000) {
      return this.cachedToken.token
    }
    let tokenUrl = `https://login.microsoftonline.com/${encodeURIComponent(this.cfg.tenantId)}/oauth2/v2.0/token`
    let form = new URLSearchParams({
      client_id: this.cfg.clientId,
      client_secret: this.cfg.clientSecret,
      scope: 'https://graph.microsoft.com/.default',
      grant_type: 'client_credentials',
    })
    let res = await fetch(tokenUrl, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: form.toString(),
      signal,
    })
    if (!res.ok) {
      let detail = await res.text().catch(() => '')
      throw new Error(`graph_token_error_${res.status}: ${detail.slice(0, 200)}`)
    }
    let data = (await res.json()) as { access_token?: string; expires_in?: number }
    if (!data.access_token) throw new Error('graph_token_missing')
    this.cachedToken = {
      token: data.access_token,
      expiresAt: Date.now() + (data.expires_in ?? 3600) * 1000,
    }
    return data.access_token
  }

  async send(message: OutboundEmail, signal?: AbortSignal): Promise<void> {
    let token = await this.getAccessToken(signal)
    let sendUrl = `https://graph.microsoft.com/v1.0/users/${encodeURIComponent(this.cfg.from)}/sendMail`
    let graphMsg: Record<string, unknown> = {
      subject: sanitizeHeaderValue(message.subject),
      body: {
        contentType: message.html ? 'HTML' : 'Text',
        content: message.html ?? message.text,
      },
      toRecipients: [{ emailAddress: { address: sanitizeHeaderValue(message.to) } }],
    }
    if (message.attachments && message.attachments.length > 0) {
      graphMsg.attachments = message.attachments.map((att) => ({
        '@odata.type': '#microsoft.graph.fileAttachment',
        name: sanitizeHeaderValue(att.filename),
        contentType: sanitizeHeaderValue(att.contentType || 'application/octet-stream'),
        contentBytes: Buffer.from(att.content, 'utf8').toString('base64'),
      }))
    }
    let res = await fetch(sendUrl, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ message: graphMsg, saveToSentItems: false }),
      signal,
    })
    if (!res.ok) {
      let detail = await res.text().catch(() => '')
      throw new Error(`graph_sendmail_error_${res.status}: ${detail.slice(0, 300)}`)
    }
  }
}

export function createMailTransport(env: NodeJS.ProcessEnv = process.env): MailTransport {
  let raw = (env.MMS_MAIL_TRANSPORT ?? '').trim().toLowerCase()
  let kind: MailTransportKind =
    raw === 'smtp' || raw === 'acs' || raw === 'graph' || raw === 'dev'
      ? raw
      : isProductionEnv()
        ? 'dev' // will fail closed inside DevMailTransport.send()
        : 'dev'

  if (kind === 'dev') {
    return new DevMailTransport()
  }

  let from = (env.MMS_MAIL_FROM ?? '').trim()
  if (!from) {
    throw new Error(`mail_transport_config_error: MMS_MAIL_FROM is required for MMS_MAIL_TRANSPORT=${kind}`)
  }

  if (kind === 'smtp') {
    let host = (env.MMS_SMTP_HOST ?? '').trim()
    let port = Number(env.MMS_SMTP_PORT ?? '587')
    if (!host || !Number.isInteger(port) || port < 1 || port > 65535) {
      throw new Error('mail_transport_config_error: valid MMS_SMTP_HOST and MMS_SMTP_PORT are required')
    }
    return new SmtpMailTransport({
      host,
      port,
      secure: (env.MMS_SMTP_SECURE ?? '').toLowerCase() === 'true' || port === 465,
      user: env.MMS_SMTP_USER || undefined,
      pass: env.MMS_SMTP_PASS || undefined,
      from,
    })
  }

  if (kind === 'acs') {
    let endpoint = (env.MMS_ACS_ENDPOINT ?? '').trim()
    let accessKey = (env.MMS_ACS_ACCESS_KEY ?? '').trim()
    if (!endpoint || !accessKey) {
      throw new Error('mail_transport_config_error: MMS_ACS_ENDPOINT and MMS_ACS_ACCESS_KEY are required for acs')
    }
    return new AcsMailTransport({ endpoint, accessKey, from })
  }

  // graph
  let tenantId = (env.MMS_GRAPH_TENANT_ID ?? '').trim()
  let clientId = (env.MMS_GRAPH_CLIENT_ID ?? '').trim()
  let clientSecret = (env.MMS_GRAPH_CLIENT_SECRET ?? '').trim()
  if (!tenantId || !clientId || !clientSecret) {
    throw new Error(
      'mail_transport_config_error: MMS_GRAPH_TENANT_ID, MMS_GRAPH_CLIENT_ID, and MMS_GRAPH_CLIENT_SECRET are required for graph',
    )
  }
  return new GraphMailTransport({ tenantId, clientId, clientSecret, from })
}
