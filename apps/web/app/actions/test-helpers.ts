import { router } from '../router.ts'
import { sessionCookie } from '../auth/session-cookie.ts'

/** Serializes a signed session cookie for HTTP integration tests. */
export async function makeSignedSessionCookie(sid: string): Promise<string> {
  let cookieVal = JSON.stringify({
    value: sid,
    expires: Date.now() + 12 * 60 * 60 * 1000,
  })
  let raw = await sessionCookie.serialize(cookieVal)
  return raw.split(';')[0] ?? ''
}

/** Fetches an HTML page and extracts its CSRF token and first Set-Cookie value. */
export async function getCsrfAndCookie(path: string): Promise<{ csrf: string; cookie: string }> {
  let res = await router.fetch(new URL(path, 'http://localhost'))
  let text = await res.text()
  let match = text.match(/name="_csrf"\s+value="([^"]+)"/)
  let cookieHeader = res.headers.get('set-cookie') ?? ''
  let sid = cookieHeader.split(';')[0] ?? ''
  return { csrf: match?.[1] ?? '', cookie: sid }
}
