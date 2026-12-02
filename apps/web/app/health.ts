// Liveness and readiness for the three deployments.
//
// Liveness answers "is this process serving HTTP". Readiness answers "can this process
// reach what it needs" — for the web tier, the auth gateway (PostgreSQL) and PostgREST.
// Both are unauthenticated and cheap: an orchestrator hits them on every probe, so a
// readiness check must never open a session, mint a JWT, or run an unbounded query.
import { probeGateway } from './auth/service.ts'

export type DependencyState = 'ok' | 'unavailable'

export interface ReadinessReport {
  status: 'ready' | 'not_ready'
  checks: Record<string, DependencyState>
}

const PROBE_TIMEOUT_MS = 2_000

async function probePostgrest(): Promise<DependencyState> {
  let baseUrl = process.env.MMS_PGRST_URL ?? 'http://127.0.0.1:3001'
  try {
    let res = await fetch(baseUrl, {
      method: 'GET',
      signal: AbortSignal.timeout(PROBE_TIMEOUT_MS),
    })
    await res.body?.cancel().catch(() => {})
    // PostgREST answers 404 at `/` when the OpenAPI document is disabled; that still
    // proves the listener is up.
    return res.ok || res.status === 404 ? 'ok' : 'unavailable'
  } catch {
    return 'unavailable'
  }
}

async function gatewayState(): Promise<DependencyState> {
  // Through the same pooled login role the request path uses, so a readiness failure
  // means the app's own credentials are unusable.
  return (await probeGateway()) ? 'ok' : 'unavailable'
}

export interface ReadinessProbes {
  gateway?: () => Promise<DependencyState>
  postgrest?: () => Promise<DependencyState>
}

export async function checkReadiness(probes: ReadinessProbes = {}): Promise<ReadinessReport> {
  let [gateway, postgrest] = await Promise.all([
    (probes.gateway ?? gatewayState)(),
    (probes.postgrest ?? probePostgrest)(),
  ])
  let checks = { gateway, postgrest }
  let ready = gateway === 'ok' && postgrest === 'ok'
  return { status: ready ? 'ready' : 'not_ready', checks }
}
