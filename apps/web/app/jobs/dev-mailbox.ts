export type MailAttachment = {
  filename: string
  contentType: string
  content: string
}

export type MailMessage = {
  id: string
  to: string
  subject: string
  payload: Record<string, unknown>
  attachments?: MailAttachment[]
  sentAt: string
}

function findLastMessage(
  messages: MailMessage[],
  predicate: (m: MailMessage) => boolean,
): MailMessage | undefined {
  for (let i = messages.length - 1; i >= 0; i--) {
    let msg = messages[i]
    if (msg && predicate(msg)) return msg
  }
  return undefined
}

class DevMailbox {
  private messages: MailMessage[] = []

  send(message: {
    to: string
    subject: string
    payload: Record<string, unknown>
    attachments?: MailAttachment[]
  }): MailMessage {
    let msg: MailMessage = {
      id: crypto.randomUUID(),
      to: message.to,
      subject: message.subject,
      payload: message.payload,
      ...(message.attachments && message.attachments.length > 0
        ? { attachments: message.attachments }
        : {}),
      sentAt: new Date().toISOString(),
    }
    this.messages.push(msg)
    return msg
  }

  getMessages(): MailMessage[] {
    return [...this.messages]
  }

  findInvite(email: string): MailMessage | undefined {
    return findLastMessage(
      this.messages,
      (m) =>
        m.to.toLowerCase() === email.toLowerCase() &&
        (m.payload.inviteUrl !== undefined || m.subject.toLowerCase().includes('invitation')),
    )
  }

  findPasswordReset(email: string): MailMessage | undefined {
    return findLastMessage(
      this.messages,
      (m) =>
        m.to.toLowerCase() === email.toLowerCase() &&
        (m.payload.resetUrl !== undefined || m.subject.toLowerCase().includes('reset')),
    )
  }

  findSurveyRequestNotification(email: string, requestId?: string): MailMessage | undefined {
    return findLastMessage(
      this.messages,
      (m) =>
        m.to.toLowerCase() === email.toLowerCase() &&
        m.payload.request_id !== undefined &&
        (!requestId || m.payload.request_id === requestId),
    )
  }

  clear(): void {
    this.messages = []
  }
}

export const devMailbox = new DevMailbox()
