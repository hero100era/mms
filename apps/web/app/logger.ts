export type LogLevel = 'debug' | 'info' | 'warn' | 'error'

export type LogFields = Record<string, unknown>

function serializeError(error: unknown): LogFields {
  if (!(error instanceof Error)) {
    return { error: String(error) }
  }
  return {
    errorName: error.name,
    errorMessage: error.message,
    ...(error.stack ? { errorStack: error.stack } : {}),
  }
}

export function log(
  level: LogLevel,
  event: string,
  fields: LogFields = {},
): void {
  let entry: LogFields = {
    timestamp: new Date().toISOString(),
    level,
    event,
    ...fields,
  }

  let line = JSON.stringify(entry)
  if (level === 'error') {
    console.error(line)
  } else if (level === 'warn') {
    console.warn(line)
  } else if (level === 'info') {
    console.info(line)
  } else {
    console.debug(line)
  }
}

export function logError(
  event: string,
  error: unknown,
  fields: LogFields = {},
): void {
  log('error', event, { ...fields, ...serializeError(error) })
}
