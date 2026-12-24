export async function extractErrorMessage(res: Response): Promise<string> {
  try {
    let ct = res.headers.get('content-type') ?? ''
    if (ct.includes('json')) {
      let data = (await res.json()) as { detail?: string; title?: string; message?: string }
      return data.detail || data.message || data.title || `Save failed (${res.status})`
    }
    let txt = (await res.text()).trim()
    return txt ? txt.slice(0, 120) : `Save failed (${res.status})`
  } catch {
    return `Save failed (${res.status})`
  }
}
