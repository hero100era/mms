import { log, logError } from '../logger.ts'

export function registerGracefulShutdown(params: {
  name: string
  drainTimeoutMs?: number
  drain: (timeoutMs: number) => Promise<boolean>
  cleanup: () => Promise<void>
}): void {
  let shuttingDown = false
  let timeoutMs = params.drainTimeoutMs ?? 15_000

  async function shutdown(signal: string): Promise<void> {
    if (shuttingDown) return
    shuttingDown = true
    try {
      log('info', `${params.name}_stopping`, { signal })
      let drainedCleanly = await params.drain(timeoutMs)
      await params.cleanup().catch(() => {})
      if (!drainedCleanly) {
        logError(`${params.name}_drain_timeout`, new Error('In-flight jobs remain active'))
        process.exit(1)
      }
      process.exit(0)
    } catch (err) {
      logError(`${params.name}_shutdown_failed`, err)
      process.exit(1)
    }
  }

  process.on('SIGINT', () => void shutdown('SIGINT'))
  process.on('SIGTERM', () => void shutdown('SIGTERM'))
}
