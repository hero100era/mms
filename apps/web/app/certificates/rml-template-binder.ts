import { RML2PDF } from 'rml2pdf'

export type CertificateFieldType =
  | 'text'
  | 'textarea'
  | 'number'
  | 'date'
  | 'checkbox'
  | 'select'
  | 'table'

export interface CertificateTableColumnDef {
  key: string
  label: string
  type?: 'text' | 'number' | 'date' | 'select'
  options?: string[]
}

export interface CertificateFieldDef {
  key: string
  label: string
  type: CertificateFieldType
  section?: string
  required?: boolean
  defaultValue?: string
  options?: string[]
  columns?: CertificateTableColumnDef[]
}

export interface CertificateEndorsementContext {
  kind: string
  anniversaryIndex?: number | null
  endorsedDate?: string | null
  placeEndorsed?: string | null
  remarks?: string | null
}

export interface CertificateRenderContext {
  mode?: 'certificate' | 'certificate_line' | 'preview'
  ship: {
    id?: string | null
    name?: string | null
    imoNumber?: string | null
    classNumber?: number | string | null
    callSign?: string | null
    officialNumber?: string | null
    mmsiNumber?: string | null
    portOfRegistry?: string | null
    grossTonnage?: number | string | null
    netTonnage?: number | string | null
    deadweight?: number | string | null
    buildYear?: number | string | null
    buildDate?: string | null
    keelLaidDate?: string | null
    length?: number | string | null
    lengthOa?: number | string | null
    lengthBp?: number | string | null
    mouldedBreadth?: number | string | null
    mouldedDepth?: number | string | null
    mouldedDraft?: number | string | null
    vesselTypeIacs?: string | null
    classNotations?: string | null
  }
  flag: {
    code?: string | null
    name?: string | null
    fullname?: string | null
  }
  party: {
    owner?: {
      name?: string | null
      imoCompanyNumber?: string | null
      email?: string | null
    }
    ismCompany?: {
      name?: string | null
      imoCompanyNumber?: string | null
      email?: string | null
    }
  }
  cert: {
    id?: string | null
    certificateNo?: number | string | null
    version?: number | string | null
    utn?: string | null
    status?: string | null
    certCode?: string | null
    certTypeName?: string | null
    validityType?: string | null
    validityTypeName?: string | null
    issuingSocietyCode?: string | null
    issueDate?: string | null
    expiryDate?: string | null
    extendedDate?: string | null
    placeOfIssue?: string | null
    description?: string | null
    remarks?: string | null
    isDraft?: boolean
    isWithdrawn?: boolean
    isSuperseded?: boolean
  }
  job?: {
    id?: string | null
    jobNo?: string | null
  }
  verify: {
    url: string
  }
  form: Record<string, unknown>
  endorsements: CertificateEndorsementContext[]
}

export interface RmlValidationResult {
  valid: boolean
  errors: string[]
  warnings: string[]
  discoveredFormFields: CertificateFieldDef[]
}

const ALLOWED_ROOT_NAMESPACES = new Set([
  'ship',
  'flag',
  'party',
  'cert',
  'job',
  'verify',
  'form',
  'this',
])

export function escapeXml(value: unknown): string {
  if (value === null || value === undefined) return ''
  let str = String(value)
  return str
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;')
}

function humanizeFieldKey(key: string): string {
  return key
    .split(/[._-]+/)
    .filter(Boolean)
    .map((part) => part.charAt(0).toUpperCase() + part.slice(1))
    .join(' ')
}

export function normalizeFieldSchema(raw: unknown): CertificateFieldDef[] {
  if (!Array.isArray(raw)) return []
  let out: CertificateFieldDef[] = []
  let seen = new Set<string>()
  for (let entry of raw) {
    if (!entry || typeof entry !== 'object') continue
    let rec = entry as Record<string, unknown>
    let key = String(rec.key ?? '').trim().replace(/^form\./, '')
    if (!key || !/^[a-zA-Z0-9_]+$/.test(key) || seen.has(key)) continue
    seen.add(key)
    let rawType = String(rec.type ?? 'text')
    let type: CertificateFieldType =
      rawType === 'textarea' ||
      rawType === 'number' ||
      rawType === 'date' ||
      rawType === 'checkbox' ||
      rawType === 'select' ||
      rawType === 'table'
        ? rawType
        : 'text'
    let options = Array.isArray(rec.options)
      ? rec.options.map((o) => String(o ?? '').trim()).filter(Boolean)
      : undefined
    let columns: CertificateTableColumnDef[] | undefined
    if (Array.isArray(rec.columns)) {
      let colSeen = new Set<string>()
      let normCols: CertificateTableColumnDef[] = []
      for (let colRaw of rec.columns) {
        if (!colRaw || typeof colRaw !== 'object') continue
        let colRec = colRaw as Record<string, unknown>
        let colKey = String(colRec.key ?? '').trim()
        if (!colKey || !/^[a-zA-Z0-9_]+$/.test(colKey) || colSeen.has(colKey)) continue
        colSeen.add(colKey)
        let rawColType = String(colRec.type ?? 'text')
        let colType: CertificateTableColumnDef['type'] =
          rawColType === 'number' || rawColType === 'date' || rawColType === 'select'
            ? rawColType
            : 'text'
        let colOptions = Array.isArray(colRec.options)
          ? colRec.options.map((o) => String(o ?? '').trim()).filter(Boolean)
          : undefined
        normCols.push({
          key: colKey,
          label: String(colRec.label ?? '').trim() || humanizeFieldKey(colKey),
          type: colType,
          ...(colOptions && colOptions.length > 0 ? { options: colOptions } : {}),
        })
      }
      if (normCols.length > 0) columns = normCols
    }
    out.push({
      key,
      label: String(rec.label ?? '').trim() || humanizeFieldKey(key),
      type,
      section: String(rec.section ?? '').trim() || 'Certificate Particulars',
      required: Boolean(rec.required),
      defaultValue:
        rec.defaultValue !== undefined && rec.defaultValue !== null
          ? String(rec.defaultValue)
          : undefined,
      ...(options && options.length > 0 ? { options } : {}),
      ...(columns && columns.length > 0 ? { columns } : {}),
    })
  }
  return out
}

/**
 * Extracts all `{{form.<key>}}` placeholders referenced in an RML template
 * and merges them with any existing admin-edited field schema definitions.
 */
export function extractFormFieldsFromRml(
  rml: string,
  existingSchema: CertificateFieldDef[] = [],
): CertificateFieldDef[] {
  let existingByKey = new Map<string, CertificateFieldDef>()
  for (let field of normalizeFieldSchema(existingSchema)) {
    existingByKey.set(field.key, field)
  }

  let discovered: CertificateFieldDef[] = []
  let seen = new Set<string>()

  // Discover {{#each form.<key>}}...{{/each}} repeatable tables first
  let eachRe = /\{\{#each\s+form\.([a-zA-Z0-9_]+)\s*\}\}([\s\S]*?)\{\{\/each\}\}/g
  let eachMatch: RegExpExecArray | null
  while ((eachMatch = eachRe.exec(rml)) !== null) {
    let key = eachMatch[1]
    let body = eachMatch[2]
    if (seen.has(key)) continue
    seen.add(key)
    let existing = existingByKey.get(key)
    if (existing) {
      discovered.push(existing)
    } else {
      let colSeen = new Set<string>()
      let cols: CertificateTableColumnDef[] = []
      let colRe = /\{\{\s*this\.([a-zA-Z0-9_]+)\s*\}\}/g
      let colMatch: RegExpExecArray | null
      while ((colMatch = colRe.exec(body)) !== null) {
        let colKey = colMatch[1]
        if (colSeen.has(colKey)) continue
        colSeen.add(colKey)
        cols.push({
          key: colKey,
          label: humanizeFieldKey(colKey),
          type: colKey.endsWith('_date')
            ? 'date'
            : colKey.endsWith('_mm') || colKey.endsWith('_m3') || colKey.endsWith('_kw') || colKey.endsWith('_kg')
              ? 'number'
              : 'text',
        })
      }
      discovered.push({
        key,
        label: humanizeFieldKey(key),
        type: 'table',
        section: 'Certificate Tables',
        required: false,
        columns: cols.length > 0 ? cols : [{ key: 'value', label: 'Value', type: 'text' }],
      })
    }
  }

  let re = /\{\{\s*(#(?:if|unless)\s+)?form\.([a-zA-Z0-9_]+)\s*\}\}/g
  let match: RegExpExecArray | null
  while ((match = re.exec(rml)) !== null) {
    let isConditional = Boolean(match[1])
    let key = match[2]
    if (seen.has(key)) continue
    seen.add(key)
    let existing = existingByKey.get(key)
    if (existing) {
      discovered.push(existing)
    } else {
      let inferredType: CertificateFieldType =
        isConditional || /^(has_|is_|include_|show_)/i.test(key)
          ? 'checkbox'
          : key.endsWith('_date')
            ? 'date'
            : key.endsWith('_mm') || key.endsWith('_count') || key.endsWith('_qty')
              ? 'number'
              : key.includes('remarks') || key.includes('summary') || key.includes('details')
                ? 'textarea'
                : 'text'
      discovered.push({
        key,
        label: humanizeFieldKey(key),
        type: inferredType,
        section: 'Certificate Particulars',
        required: false,
      })
    }
  }

  // Keep any manually declared schema fields even if not yet placed in RML
  for (let [key, field] of existingByKey) {
    if (!seen.has(key)) {
      discovered.push(field)
    }
  }

  return discovered
}

function lookupPath(root: Record<string, unknown>, path: string): unknown {
  let parts = path.split('.')
  let cur: unknown = root
  for (let part of parts) {
    if (cur === null || cur === undefined || typeof cur !== 'object') return undefined
    cur = (cur as Record<string, unknown>)[part]
  }
  return cur
}

function isTruthy(val: unknown): boolean {
  if (Array.isArray(val)) return val.length > 0
  if (typeof val === 'string') {
    let norm = val.trim().toLowerCase()
    if (!norm || norm === 'no' || norm === 'false' || norm === '0' || norm === 'off') {
      return false
    }
    return true
  }
  return Boolean(val)
}

function formatScalar(val: unknown): string {
  if (val === null || val === undefined || val === '') return '—'
  if (typeof val === 'boolean') return val ? 'Yes' : 'No'
  return String(val)
}

function injectWatermark(rml: string, watermarkText: string): string {
  let safeText = escapeXml(watermarkText)
  let watermarkSnippet = `
        <saveState/>
        <translate dx="297" dy="420"/>
        <rotate degrees="42"/>
        <fill color="#dc2626"/>
        <setFont name="Helvetica-Bold" size="44"/>
        <drawCentredString x="0" y="0">${safeText}</drawCentredString>
        <restoreState/>`

  if (/<pageGraphics>[\s\S]*?<\/pageGraphics>/i.test(rml)) {
    return rml.replace(/<\/pageGraphics>/i, `${watermarkSnippet}\n      </pageGraphics>`)
  }
  if (/<\/pageTemplate>/i.test(rml)) {
    return rml.replace(
      /<\/pageTemplate>/i,
      `<pageGraphics>${watermarkSnippet}\n      </pageGraphics>\n    </pageTemplate>`,
    )
  }
  return rml
}

/**
 * Deterministic, XML-escaping RML template binder.
 * Supports:
 * - `{{#each endorsements}}...{{/each}}`
 * - `{{#if path}}...{{/if}}` and `{{#unless path}}...{{/unless}}`
 * - `{{ship.*}}`, `{{flag.*}}`, `{{party.*}}`, `{{cert.*}}`, `{{job.*}}`, `{{verify.url}}`, `{{form.*}}`
 */
export function bindCertificateRml(
  rml: string,
  context: CertificateRenderContext,
  options?: { watermark?: string | null },
): string {
  let root: Record<string, unknown> = {
    ship: context.ship ?? {},
    flag: context.flag ?? {},
    party: context.party ?? {},
    cert: context.cert ?? {},
    job: context.job ?? {},
    verify: context.verify ?? { url: '' },
    form: context.form ?? {},
    endorsements: context.endorsements ?? [],
  }

  // 0. Normalize ReportLab-style RML syntax to rml2pdf conventions:
  //    - <color id="..." RGB="#hex"/> -> value="#hex" (rml2pdf expects numeric triples for RGB and falls back to black)
  //    - <barCode code="QR" ...>payload</barCode> -> <barCode type="qrcode" text="false" ...>payload</barCode>
  let normalizedRml = rml
    .replace(
      /(<color\b[^>]*?)\s+RGB=(["'])(#[0-9a-fA-F]{3,8})\2/gi,
      '$1 value=$2$3$2',
    )
    .replace(
      /<barCode\b([^>]*?)\s+code=(["'])QR\2([^>]*)>/gi,
      '<barCode$1 type="qrcode" text="false"$3>',
    )

  // 1. Expand {{#each <path>}}...{{/each}}
  let bound = normalizedRml.replace(
    /\{\{#each\s+([a-zA-Z0-9_.]+)\s*\}\}([\s\S]*?)\{\{\/each\}\}/g,
    (_full, listPath: string, body: string) => {
      let arr = lookupPath(root, listPath)
      if (!Array.isArray(arr) || arr.length === 0) {
        // If the loop body is a table row (<tr>...</tr>), render a clean empty-state row
        if (/<tr\b/i.test(body)) {
          let tdCount = (body.match(/<td\b/gi) ?? []).length || 1
          let emptyLabel = listPath === 'endorsements' ? 'No endorsements recorded.' : 'None'
          let cells = [emptyLabel]
            .concat(Array(Math.max(0, tdCount - 1)).fill('—'))
            .map((c) => `<td>${escapeXml(c)}</td>`)
            .join('')
          return `<tr>${cells}</tr>`
        }
        return ''
      }
      return arr
        .map((item) => {
          let itemScope: Record<string, unknown> = { ...root, this: item }
          return body.replace(/\{\{\s*([a-zA-Z0-9_.]+)\s*\}\}/g, (_m, tokenPath: string) => {
            let val = lookupPath(itemScope, tokenPath)
            return escapeXml(formatScalar(val))
          })
        })
        .join('\n')
    },
  )

  // 2. Expand {{#if <path>}}...{{/if}} and {{#unless <path>}}...{{/unless}} (innermost-first for nesting)
  let condRe = /\{\{#(if|unless)\s+([a-zA-Z0-9_.]+)\s*\}\}((?:(?!\{\{#(?:if|unless)\b)[\s\S])*?)\{\{\/\1\}\}/g
  for (let pass = 0; pass < 16; pass++) {
    let next = bound.replace(
      condRe,
      (_full, kind: string, condPath: string, body: string) => {
        let truthy = isTruthy(lookupPath(root, condPath))
        return (kind === 'if' ? truthy : !truthy) ? body : ''
      },
    )
    if (next === bound) break
    bound = next
  }

  // 3. Replace scalar {{path}} tokens with XML-escaped values
  bound = bound.replace(/\{\{\s*([a-zA-Z0-9_.]+)\s*\}\}/g, (_full, tokenPath: string) => {
    let val = lookupPath(root, tokenPath)
    return escapeXml(formatScalar(val))
  })

  // 4. Optional watermark
  let watermark =
    options?.watermark !== undefined
      ? options.watermark
      : context.cert.isWithdrawn
        ? 'WITHDRAWN'
        : context.cert.isSuperseded
          ? 'SUPERSEDED'
          : context.cert.isDraft
            ? 'DRAFT — NOT FOR USE'
            : null

  if (watermark) {
    bound = injectWatermark(bound, watermark)
  }

  return bound
}

export function buildSampleRenderContext(
  certCode: string,
  fieldSchema: CertificateFieldDef[],
  origin = 'https://mms.example.org',
): CertificateRenderContext {
  let form: Record<string, unknown> = {}
  for (let field of fieldSchema) {
    if (field.defaultValue !== undefined && field.defaultValue !== '') {
      form[field.key] = field.defaultValue
    } else if (field.type === 'number') {
      form[field.key] = '2450'
    } else if (field.type === 'date') {
      form[field.key] = '2026-12-20'
    } else if (field.type === 'checkbox') {
      form[field.key] = 'Yes'
    } else if (field.type === 'select') {
      form[field.key] = field.options?.[0] ?? `Sample ${field.label}`
    } else if (field.type === 'table') {
      let cols = field.columns && field.columns.length > 0
        ? field.columns
        : [{ key: 'item', label: 'Item', type: 'text' as const }]
      form[field.key] = [1, 2].map((n) => {
        let row: Record<string, string> = {}
        for (let col of cols) {
          if (col.type === 'number') row[col.key] = String(n * 12.5)
          else if (col.type === 'date') row[col.key] = '2026-12-20'
          else if (col.type === 'select') row[col.key] = col.options?.[0] ?? 'Option 1'
          else row[col.key] = `Sample ${col.label} #${n}`
        }
        return row
      })
    } else {
      form[field.key] = `Sample ${field.label}`
    }
  }
  let utn = 'MMS-2026-SAMPLE01'
  let cleanOrigin = origin.replace(/\/+$/, '')

  return {
    mode: 'preview',
    ship: {
      name: 'MV PACIFIC HORIZON',
      imoNumber: '9876543',
      classNumber: '240819',
      callSign: '3EAB9',
      officialNumber: '54321-PEXT',
      mmsiNumber: '352987654',
      portOfRegistry: 'Panama',
      grossTonnage: '32450',
      netTonnage: '18920',
      deadweight: '56800',
      buildYear: 2021,
      buildDate: '2021-05-14',
      keelLaidDate: '2020-02-10',
      length: '189.90',
      lengthOa: '199.90',
      lengthBp: '192.40',
      mouldedBreadth: '32.26',
      mouldedDepth: '18.50',
      mouldedDraft: '12.80',
      vesselTypeIacs: 'BC',
      classNotations: 'C ✠; bulk carrier ESP CSR-BC-A; unrestricted navigation; ✠AUT-UMS',
    },
    flag: {
      code: 'PA',
      name: 'Panama',
      fullname: 'Republic of Panama',
    },
    party: {
      owner: {
        name: 'Pacific Horizon Maritime S.A.',
        imoCompanyNumber: '6012345',
        email: 'ops@pacifichorizon.example',
      },
      ismCompany: {
        name: 'Horizon Ship Management Pte. Ltd.',
        imoCompanyNumber: '5987654',
        email: 'safety@horizonship.example',
      },
    },
    cert: {
      certificateNo: '20260042',
      version: 1,
      utn,
      status: 'V',
      certCode: certCode || 'CL',
      certTypeName: certCode === 'LL' ? 'International Convention on Load Lines' : 'Classification',
      validityType: 'F',
      validityTypeName: 'Full Term',
      issuingSocietyCode: 'MMS',
      issueDate: '2026-12-20',
      expiryDate: '2031-12-19',
      extendedDate: '',
      placeOfIssue: 'Singapore',
      description: 'Sample certificate preview',
      remarks: '',
      isDraft: true,
      isWithdrawn: false,
      isSuperseded: false,
    },
    job: {
      jobNo: 'SRV-2026-0042',
    },
    verify: {
      url: `${cleanOrigin}/verify/${utn}`,
    },
    form,
    endorsements: [
      {
        kind: 'Annual Survey (1st)',
        anniversaryIndex: 1,
        endorsedDate: '2027-11-18',
        placeEndorsed: 'Rotterdam',
        remarks: 'Found in satisfactory condition.',
      },
    ],
  }
}

/**
 * Validates RML template XML structure using `RML2PDF.parse()` and checks placeholder namespaces.
 */
export async function validateCertificateTemplateRml(
  rml: string,
  existingSchema: CertificateFieldDef[] = [],
): Promise<RmlValidationResult> {
  let errors: string[] = []
  let warnings: string[] = []

  let trimmed = (rml ?? '').trim()
  if (!trimmed) {
    return {
      valid: false,
      errors: ['RML template content cannot be empty.'],
      warnings,
      discoveredFormFields: [],
    }
  }

  let discoveredFormFields = extractFormFieldsFromRml(trimmed, existingSchema)

  // Check placeholder namespaces
  let tokenRe = /\{\{\s*(?:#(?:each|if|unless)\s+|\/(?:each|if|unless))?([a-zA-Z0-9_.]+)?\s*\}\}/g
  let m: RegExpExecArray | null
  while ((m = tokenRe.exec(trimmed)) !== null) {
    let path = m[1]
    if (!path) continue
    let rootNs = path.split('.')[0]
    if (!ALLOWED_ROOT_NAMESPACES.has(rootNs) && rootNs !== 'endorsements') {
      warnings.push(`Unknown placeholder namespace "{{${path}}}" — expected ship.*, flag.*, party.*, cert.*, job.*, verify.*, or form.*`)
    }
  }

  // Test-bind with sample context and parse via RML2PDF
  try {
    let sampleCtx = buildSampleRenderContext('CL', discoveredFormFields)
    let bound = bindCertificateRml(trimmed, sampleCtx, { watermark: null })
    let converter = new RML2PDF()
    await converter.parse(bound)
  } catch (err) {
    let msg = err instanceof Error ? err.message : String(err)
    errors.push(`RML parse error: ${msg}`)
  }

  return {
    valid: errors.length === 0,
    errors,
    warnings,
    discoveredFormFields,
  }
}
