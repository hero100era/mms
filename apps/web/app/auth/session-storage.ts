// Server-only. Persists both authenticated sessions (iam.session) and
// pre-authentication sessions (iam.pre_auth_session) in PostgreSQL through
// auth_gateway functions so multi-replica deployments share CSRF/OAuth state
// and enforce immediate session revocation with zero cross-replica lag (R2-H01).
import { Session } from 'remix/session'
import type { SessionStorage } from 'remix/session'

import { authCall } from './gateway-client.ts'
import type { SessionAuth } from './context.ts'

type SessionData = Session['data']

type SessionRow = {
  session_id: string
  user_id: string
  user_kind: 'internal' | 'external'
  active_role: string
  auth_method: 'entra' | 'microsoft' | 'google' | 'pwd'
  data: SessionData
  idle_expires_at: string
  expires_at: string
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const DEFAULT_TOUCH_THROTTLE_MS = 60_000
const MAX_TOUCH_CACHE_ENTRIES = 10_000

export interface DbSessionStorageOptions {
  /** Minimum interval between `auth.session_touch` write calls for the same session ID (P-3). */
  touchThrottleMs?: number
}

export class DbSessionStorage implements SessionStorage {
  // Tracks session IDs that were loaded from iam.session in read() so save()
  // can distinguish a newly authenticated/rotated session from one that was
  // revoked or expired while the request was in flight.
  private readonly loadedAuthSessionIds = new WeakMap<Session, string>()
  // Throttles last_seen_at UPDATE writes (auth.session_touch) to at most once
  // per touchThrottleMs while still reading iam.session on every request so
  // revocation and expiry take effect immediately across all replicas (P-3).
  private readonly lastTouchedAt = new Map<string, number>()
  private readonly touchThrottleMs: number

  constructor(options: DbSessionStorageOptions = {}) {
    this.touchThrottleMs = options.touchThrottleMs ?? DEFAULT_TOUCH_THROTTLE_MS
  }

  private recordTouch(sessionId: string, now: number): void {
    if (this.lastTouchedAt.size >= MAX_TOUCH_CACHE_ENTRIES && !this.lastTouchedAt.has(sessionId)) {
      let oldest = this.lastTouchedAt.keys().next().value
      if (oldest !== undefined) this.lastTouchedAt.delete(oldest)
    }
    this.lastTouchedAt.set(sessionId, now)
  }

  async read(cookie: string | null): Promise<Session> {
    if (!cookie) return new Session()

    if (UUID_RE.test(cookie)) {
      let now = Date.now()
      let lastTouched = this.lastTouchedAt.get(cookie)
      let shouldTouch =
        this.touchThrottleMs <= 0 ||
        lastTouched === undefined ||
        now - lastTouched >= this.touchThrottleMs
      let row = shouldTouch
        ? await authCall<SessionRow | null>('auth.session_touch', [cookie])
        : await authCall<SessionRow | null>('auth.session_read', [cookie])
      if (row) {
        if (shouldTouch) this.recordTouch(cookie, now)
        let session = new Session(cookie, row.data)
        this.loadedAuthSessionIds.set(session, cookie)
        return session
      }
      this.lastTouchedAt.delete(cookie)
    }

    let preData = await authCall<SessionData | null>('auth.pre_auth_read', [cookie])
    return preData ? new Session(cookie, preData) : new Session()
  }

  async save(session: Session): Promise<string | null> {
    if (session.destroyed) {
      this.lastTouchedAt.delete(session.id)
      if (UUID_RE.test(session.id)) {
        await authCall('auth.session_revoke_reason', [session.id, 'logout'])
      }
      await authCall('auth.pre_auth_delete', [session.id])
      return ''
    }
    if (session.deleteId) {
      this.lastTouchedAt.delete(session.deleteId)
      if (UUID_RE.test(session.deleteId)) {
        await authCall('auth.session_revoke_reason', [session.deleteId, 'rotated'])
      }
      await authCall('auth.pre_auth_delete', [session.deleteId])
    }

    let auth = session.get('auth') as SessionAuth | undefined

    if (!auth) {
      if (UUID_RE.test(session.id)) {
        let existing = await authCall<SessionRow | null>('auth.session_read', [session.id])
        if (existing) {
          if (session.dirty) {
            await authCall('auth.session_write', [session.id, JSON.stringify(session.data)])
          }
          return null
        }
      }
      if (!session.dirty) {
        return null
      }
      // An anonymous page view can create a fresh, empty pre-auth session. Writing it
      // would make every unauthenticated GET an upsert the caller controls, so an empty
      // session is left to the in-memory object and never persisted.
      if (session.size === 0) {
        return null
      }
      await authCall('auth.pre_auth_write', [session.id, JSON.stringify(session.data)])
      return session.id
    }

    // P-3: For an already-verified authenticated session whose data was not mutated
    // during the request, skip the redundant session_read round-trip in save().
    if (!session.dirty && this.loadedAuthSessionIds.get(session) === session.id) {
      return null
    }

    let existing = UUID_RE.test(session.id)
      ? await authCall<SessionRow | null>('auth.session_read', [session.id])
      : null

    if (existing) {
      if (session.dirty) {
        await authCall('auth.session_write', [session.id, JSON.stringify(session.data)])
      }
      return session.id
    }

    // If this session ID was loaded from iam.session in read() and was not rotated
    // via regenerateId(), a null session_read means it was revoked or expired
    // mid-request. Clear the cookie instead of colliding (23505) or resurrecting it.
    if (this.loadedAuthSessionIds.get(session) === session.id) {
      this.lastTouchedAt.delete(session.id)
      return ''
    }

    // C-8: Atomic session_create + session_write + pre_auth_delete in one DB transaction.
    await authCall('auth.session_establish', [
      auth.userId,
      auth.authMethod,
      auth.activeRole,
      auth.clientIp ?? null,
      auth.userAgent ?? null,
      session.id,
      JSON.stringify(session.data),
    ])
    this.recordTouch(session.id, Date.now())
    return session.id
  }
}
