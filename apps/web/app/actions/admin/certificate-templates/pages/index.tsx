import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { CertificateTemplateRow } from '@mms/pgrst-client'

import { routes } from '../../../../routes.ts'
import { AdminShell } from '../../components/admin-shell.tsx'
import {
  alertBannerStyle,
  badgeToneStyles,
  dataTableStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  inputFieldStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionTitleStyle,
  successBannerStyle,
  tableRegionStyle,
} from '../../../theme.ts'
import {
  normalizeFieldSchema,
  type CertificateFieldDef,
} from '../../../../certificates/rml-template-binder.ts'

export interface CertificateTemplatesPageProps {
  role: string
  csrf: string
  templates: CertificateTemplateRow[]
  selected: CertificateTemplateRow | null
  isNew: boolean
  statusFilter: string
  certTypes: Array<{ code: string; description: string }>
  flags: Array<{ code: string; name: string; fullname?: string | null }>
  validityTypes: Array<{ code: string; name: string }>
  documentOutcomes: Array<{ code: string; name: string }>
  message?: string | null
  error?: string | null
}

function statusBadge(status: string) {
  if (status === 'published') return badgeToneStyles.success
  if (status === 'retired') return badgeToneStyles.neutral
  return badgeToneStyles.warn
}

export function CertificateTemplatesPage(handle: Handle<CertificateTemplatesPageProps>) {
  return () => {
    let {
      role,
      csrf,
      templates,
      selected,
      isNew,
      statusFilter,
      certTypes,
      flags,
      validityTypes,
      documentOutcomes,
      message,
      error,
    } = handle.props

    let filtered = statusFilter
      ? templates.filter((t) => t.status === statusFilter)
      : templates

    let schemaFields: CertificateFieldDef[] = selected
      ? normalizeFieldSchema(selected.field_schema)
      : []

    let isEditable = isNew || !selected || selected.status === 'draft'

    return (
      <AdminShell
        title="Certificate Templates (RML) · Admin · MMS"
        role={role}
        activeKey="certificate-templates"
        breadcrumbs={[{ label: 'Certificate templates' }]}
      >
        <div mix={headerRowStyle}>
          <div>
            <h1 mix={pageTitleStyle}>Certificate Templates (RML &amp; e-Certificates)</h1>
            <p mix={subtitleStyle}>
              Upload and govern versioned RML templates for <code>rml2pdf</code> generation. System
              placeholders bind automatically from master records; <code>{'{{form.*}}'}</code> fields
              are captured once per ship and carried forward across renewals and re-issues.
            </p>
          </div>
          <div mix={headerActionsStyle}>
            <a
              href={`${routes.admin.certificateTemplates.index.href()}?new=1`}
              mix={primaryLinkButtonStyle}
            >
              + New Template
            </a>
            <a href={routes.verify.index.href()} target="_blank" rel="noreferrer" mix={secondaryLinkButtonStyle}>
              Public Verify Portal
            </a>
          </div>
        </div>

        {message ? <div mix={successBannerStyle}>{message}</div> : null}
        {error ? <div mix={alertBannerStyle}>{error}</div> : null}

        <div mix={workspaceGridStyle}>
          {/* Left column: Template catalog */}
          <section mix={panelCardStyle}>
            <div mix={cardHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Templates ({filtered.length})</h2>
              <div mix={filterPillsStyle}>
                {[
                  { key: '', label: 'All' },
                  { key: 'published', label: 'Published' },
                  { key: 'draft', label: 'Draft' },
                  { key: 'retired', label: 'Retired' },
                ].map((f) => {
                  let active = statusFilter === f.key
                  let href = f.key
                    ? `${routes.admin.certificateTemplates.index.href()}?status=${encodeURIComponent(f.key)}`
                    : routes.admin.certificateTemplates.index.href()
                  return (
                    <a
                      key={f.key || 'all'}
                      href={href}
                      mix={active ? filterPillActiveStyle : filterPillStyle}
                    >
                      {f.label}
                    </a>
                  )
                })}
              </div>
            </div>

            {filtered.length === 0 ? (
              <p mix={mutedTextStyle}>No certificate templates match this filter.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead>
                    <tr>
                      <th>Code</th>
                      <th>Name &amp; Targeting</th>
                      <th>Status</th>
                      <th>PDF</th>
                    </tr>
                  </thead>
                  <tbody>
                    {filtered.map((t) => {
                      let isCurrent = !isNew && selected?.code === t.code
                      return (
                        <tr key={t.code} mix={isCurrent ? selectedRowStyle : undefined}>
                          <td>
                            <a
                              href={`${routes.admin.certificateTemplates.index.href()}?code=${encodeURIComponent(t.code)}`}
                              mix={codeLinkStyle}
                            >
                              {t.code}
                            </a>
                            <div mix={tinyMetaStyle}>v{t.version}</div>
                          </td>
                          <td>
                            <div mix={strongNameStyle}>{t.name}</div>
                            <div mix={tinyMetaStyle}>
                              {t.cert_code || '—'} · {t.flag_code ? `Flag ${t.flag_code}` : 'All Flags'} ·{' '}
                              {t.validity_type || 'Any Validity'}
                              {t.document_outcome_code ? ` · ${t.document_outcome_code}` : ''}
                            </div>
                          </td>
                          <td>
                            <span mix={statusBadge(t.status)}>{t.status}</span>
                          </td>
                          <td>
                            {t.rml_content ? (
                              <a
                                href={routes.admin.certificateTemplates.preview.href({ code: t.code })}
                                target="_blank"
                                rel="noreferrer"
                                mix={tinyLinkStyle}
                              >
                                Preview
                              </a>
                            ) : (
                              <span mix={tinyMetaStyle}>No RML</span>
                            )}
                          </td>
                        </tr>
                      )
                    })}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          {/* Right column: Authoring, upload, schema & lifecycle */}
          <section mix={panelCardStyle}>
            <div mix={cardHeaderRowStyle}>
              <div>
                <h2 mix={sectionTitleStyle}>
                  {isNew || !selected
                    ? 'New Certificate Template'
                    : `${selected.code} — ${selected.name}`}
                </h2>
                {selected && !isNew ? (
                  <div mix={tinyMetaStyle}>
                    Status: <span mix={statusBadge(selected.status)}>{selected.status}</span>
                    {selected.rml_sha256 ? (
                      <>
                        {' '}
                        · SHA-256:{' '}
                        <span mix={monoTextStyle}>{selected.rml_sha256.slice(0, 12)}…</span>
                      </>
                    ) : null}
                    {selected.parent_template_code ? (
                      <> · Cloned from {selected.parent_template_code}</>
                    ) : null}
                  </div>
                ) : null}
              </div>

              {selected && !isNew ? (
                <div mix={actionRowStyle}>
                  {selected.rml_content ? (
                    <a
                      href={routes.admin.certificateTemplates.preview.href({ code: selected.code })}
                      target="_blank"
                      rel="noreferrer"
                      mix={secondaryLinkButtonStyle}
                    >
                      Preview Sample PDF
                    </a>
                  ) : null}
                  {selected.status === 'draft' ? (
                    <form
                      method="post"
                      action={routes.admin.certificateTemplates.publish.href()}
                      mix={inlineFormStyle}
                    >
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="code" value={selected.code} />
                      <button type="submit" mix={primaryLinkButtonStyle}>
                        Publish
                      </button>
                    </form>
                  ) : null}
                  {selected.status === 'published' ? (
                    <form
                      method="post"
                      action={routes.admin.certificateTemplates.retire.href()}
                      mix={inlineFormStyle}
                    >
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="code" value={selected.code} />
                      <button type="submit" mix={secondaryLinkButtonStyle}>
                        Retire
                      </button>
                    </form>
                  ) : null}
                </div>
              ) : null}
            </div>

            {!isEditable && selected ? (
              <div mix={immutableNoticeStyle}>
                <strong>Immutable template ({selected.status}).</strong> Published and retired
                templates are frozen so historical certificates remain auditable. Clone a new draft
                revision below to make changes.
                <form
                  method="post"
                  action={routes.admin.certificateTemplates.clone.href()}
                  mix={cloneFormStyle}
                >
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="source_code" value={selected.code} />
                  <input
                    type="text"
                    name="new_code"
                    required
                    maxLength={32}
                    placeholder="New code (e.g. CL-V2)"
                    mix={[inputFieldStyle, compactInputStyle]}
                  />
                  <input
                    type="text"
                    name="new_version"
                    placeholder="New version (e.g. 2.0)"
                    mix={[inputFieldStyle, compactInputStyle]}
                  />
                  <button type="submit" mix={primaryLinkButtonStyle}>
                    Clone as Draft
                  </button>
                </form>
              </div>
            ) : null}

            <form
              method="post"
              action={routes.admin.certificateTemplates.upsert.href()}
              encType="multipart/form-data"
              mix={formStackStyle}
            >
              <input type="hidden" name="_csrf" value={csrf} />
              {selected && !isNew ? (
                <input type="hidden" name="expected_row_version" value={String(selected.row_version)} />
              ) : null}

              <div mix={twoColRowStyle}>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="tpl-code" mix={fieldLabelStyle}>
                    Template Code *
                  </label>
                  <input
                    id="tpl-code"
                    name="code"
                    type="text"
                    required
                    maxLength={32}
                    readOnly={!isNew && Boolean(selected)}
                    defaultValue={isNew ? '' : selected?.code ?? ''}
                    placeholder="e.g. CL-PA-F"
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="tpl-version" mix={fieldLabelStyle}>
                    Version *
                  </label>
                  <input
                    id="tpl-version"
                    name="version"
                    type="text"
                    required
                    maxLength={20}
                    disabled={!isEditable}
                    defaultValue={isNew ? '1.0' : selected?.version ?? '1.0'}
                    placeholder="1.0"
                    mix={inputFieldStyle}
                  />
                </div>
              </div>

              <div mix={fieldGroupStyle}>
                <label htmlFor="tpl-name" mix={fieldLabelStyle}>
                  Template Name *
                </label>
                <input
                  id="tpl-name"
                  name="name"
                  type="text"
                  required
                  maxLength={100}
                  disabled={!isEditable}
                  defaultValue={isNew ? '' : selected?.name ?? ''}
                  placeholder="e.g. Panama Full-Term Safety Equipment Certificate (Form E)"
                  mix={inputFieldStyle}
                />
              </div>

              <div mix={twoColRowStyle}>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="tpl-cert-code" mix={fieldLabelStyle}>
                    Certificate Type *
                  </label>
                  <select
                    id="tpl-cert-code"
                    name="cert_code"
                    required
                    disabled={!isEditable}
                    defaultValue={isNew ? '' : selected?.cert_code ?? ''}
                    mix={inputFieldStyle}
                  >
                    <option value="">Select certificate type…</option>
                    {certTypes.map((ct) => (
                      <option key={ct.code} value={ct.code}>
                        {ct.code} — {ct.description}
                      </option>
                    ))}
                  </select>
                </div>

                <div mix={fieldGroupStyle}>
                  <label htmlFor="tpl-flag" mix={fieldLabelStyle}>
                    Flag Administration (optional)
                  </label>
                  <select
                    id="tpl-flag"
                    name="flag_code"
                    disabled={!isEditable}
                    defaultValue={isNew ? '' : selected?.flag_code ?? ''}
                    mix={inputFieldStyle}
                  >
                    <option value="">All Flags (Standard / IMO form)</option>
                    {flags.map((f) => (
                      <option key={f.code} value={f.code}>
                        {f.code} — {f.fullname || f.name}
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <div mix={twoColRowStyle}>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="tpl-validity" mix={fieldLabelStyle}>
                    Validity Type (optional)
                  </label>
                  <select
                    id="tpl-validity"
                    name="validity_type"
                    disabled={!isEditable}
                    defaultValue={isNew ? '' : selected?.validity_type ?? ''}
                    mix={inputFieldStyle}
                  >
                    <option value="">Any Validity (Full Term / Interim / Short Term)</option>
                    {validityTypes.map((vt) => (
                      <option key={vt.code} value={vt.code}>
                        {vt.code} — {vt.name}
                      </option>
                    ))}
                  </select>
                </div>

                <div mix={fieldGroupStyle}>
                  <label htmlFor="tpl-outcome" mix={fieldLabelStyle}>
                    Document Outcome (optional)
                  </label>
                  <select
                    id="tpl-outcome"
                    name="document_outcome_code"
                    disabled={!isEditable}
                    defaultValue={isNew ? '' : selected?.document_outcome_code ?? ''}
                    mix={inputFieldStyle}
                  >
                    <option value="">Any Outcome</option>
                    {documentOutcomes.map((o) => (
                      <option key={o.code} value={o.code}>
                        {o.code} — {o.name}
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <div mix={fieldGroupStyle}>
                <label htmlFor="tpl-desc" mix={fieldLabelStyle}>
                  Description / Notes
                </label>
                <input
                  id="tpl-desc"
                  name="description"
                  type="text"
                  disabled={!isEditable}
                  defaultValue={isNew ? '' : selected?.description ?? ''}
                  placeholder="Revision notes, IMO resolution reference, or Flag circular number"
                  mix={inputFieldStyle}
                />
              </div>

              {isEditable ? (
                <div mix={fieldGroupStyle}>
                  <label htmlFor="tpl-file" mix={fieldLabelStyle}>
                    Upload RML File (.rml / .xml)
                  </label>
                  <input
                    id="tpl-file"
                    name="rml_file"
                    type="file"
                    accept=".rml,.xml,text/xml,application/xml"
                    mix={inputFieldStyle}
                  />
                  <div mix={tinyMetaStyle}>
                    Uploading a file replaces the RML source below, validates it with{' '}
                    <code>RML2PDF.parse()</code>, and auto-discovers any <code>{'{{form.*}}'}</code>{' '}
                    fields.
                  </div>
                </div>
              ) : null}

              <div mix={fieldGroupStyle}>
                <label htmlFor="tpl-rml" mix={fieldLabelStyle}>
                  RML Template Source
                </label>
                <textarea
                  id="tpl-rml"
                  name="rml_content"
                  rows={14}
                  disabled={!isEditable}
                  defaultValue={isNew ? '' : selected?.rml_content ?? ''}
                  placeholder={'<?xml version="1.0" encoding="utf-8"?>\n<document filename="cert.pdf">...</document>'}
                  mix={[inputFieldStyle, codeTextareaStyle]}
                />
              </div>

              <div mix={placeholderBoxStyle}>
                <div mix={strongNameStyle}>Supported Placeholders</div>
                <div mix={tinyMetaStyle}>
                  <strong>Auto-bound master data:</strong>{' '}
                  <code>{'{{ship.name}}'}</code>, <code>{'{{ship.imoNumber}}'}</code>,{' '}
                  <code>{'{{ship.callSign}}'}</code>, <code>{'{{ship.portOfRegistry}}'}</code>,{' '}
                  <code>{'{{ship.grossTonnage}}'}</code>, <code>{'{{ship.classNotations}}'}</code>,{' '}
                  <code>{'{{flag.fullname}}'}</code>, <code>{'{{party.owner.name}}'}</code>,{' '}
                  <code>{'{{party.ismCompany.name}}'}</code>, <code>{'{{cert.certificateNo}}'}</code>,{' '}
                  <code>{'{{cert.utn}}'}</code>, <code>{'{{cert.issueDate}}'}</code>,{' '}
                  <code>{'{{cert.expiryDate}}'}</code>, <code>{'{{cert.placeOfIssue}}'}</code>,{' '}
                  <code>{'{{verify.url}}'}</code>,{' '}
                  <code>{'{{#each endorsements}}...{{/each}}'}</code>
                </div>
                <div mix={tinyMetaStyle}>
                  <strong>Reusable ship certificate fields:</strong> Use{' '}
                  <code>{'{{form.your_field_key}}'}</code> — automatically discovered and saved to the
                  ship&apos;s certificate profile so surveyors never re-type them on renewals.
                </div>
              </div>

              <div mix={fieldGroupStyle}>
                <label htmlFor="tpl-schema" mix={fieldLabelStyle}>
                  Reusable Form Field Schema (JSON — auto-populated from {'{{form.*}}'})
                </label>
                {schemaFields.length > 0 ? (
                  <div mix={schemaChipsStyle}>
                    {schemaFields.map((f) => (
                      <span key={f.key} mix={badgeToneStyles.info}>
                        {f.key} ({f.type}
                        {f.required ? ', req' : ''})
                      </span>
                    ))}
                  </div>
                ) : null}
                <textarea
                  id="tpl-schema"
                  name="field_schema_json"
                  rows={5}
                  disabled={!isEditable}
                  defaultValue={
                    schemaFields.length > 0 ? JSON.stringify(schemaFields, null, 2) : '[]'
                  }
                  mix={[inputFieldStyle, codeTextareaStyle]}
                />
              </div>

              {isEditable ? (
                <div mix={actionRowStyle}>
                  <button type="submit" mix={primaryLinkButtonStyle}>
                    {isNew || !selected ? 'Create Draft Template' : 'Save Draft & Validate RML'}
                  </button>
                </div>
              ) : null}
            </form>
          </section>
        </div>
      </AdminShell>
    )
  }
}

const headerRowStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'flex-start',
  flexWrap: 'wrap',
  gap: '1rem',
  marginBottom: '1rem',
})

const pageTitleStyle = css({
  margin: '0 0 0.25rem',
  fontSize: '1.45rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const subtitleStyle = css({
  margin: 0,
  color: 'var(--muted)',
  fontSize: '0.9rem',
  maxWidth: '58rem',
})

const headerActionsStyle = css({
  display: 'flex',
  gap: '0.5rem',
  alignItems: 'center',
})

const workspaceGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(20rem, 1.05fr) minmax(24rem, 1.45fr)',
  gap: '1rem',
  alignItems: 'start',
})

const cardHeaderRowStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'flex-start',
  flexWrap: 'wrap',
  gap: '0.75rem',
  marginBottom: '0.85rem',
})

const filterPillsStyle = css({
  display: 'flex',
  gap: '0.35rem',
  flexWrap: 'wrap',
})

const filterPillBase = {
  padding: '0.2rem 0.55rem',
  borderRadius: '999px',
  fontSize: '0.76rem',
  fontWeight: 600,
  textDecoration: 'none',
  borderWidth: '1px',
  borderStyle: 'solid',
}

const filterPillStyle = css({
  ...filterPillBase,
  color: 'var(--ink)',
  backgroundColor: 'var(--panel-subtle)',
  borderColor: 'var(--line)',
})

const filterPillActiveStyle = css({
  ...filterPillBase,
  color: '#ffffff',
  backgroundColor: 'var(--accent)',
  borderColor: 'var(--accent)',
})

const selectedRowStyle = css({
  backgroundColor: 'var(--panel-subtle)',
})

const codeLinkStyle = css({
  fontWeight: 700,
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, monospace',
  color: 'var(--accent)',
  textDecoration: 'none',
})

const strongNameStyle = css({
  fontWeight: 600,
  fontSize: '0.88rem',
  color: 'var(--ink)',
})

const tinyMetaStyle = css({
  fontSize: '0.76rem',
  color: 'var(--muted)',
  marginTop: '0.15rem',
})

const tinyLinkStyle = css({
  fontSize: '0.8rem',
  fontWeight: 600,
  color: 'var(--accent)',
  textDecoration: 'none',
})

const mutedTextStyle = css({
  color: 'var(--muted)',
  fontSize: '0.88rem',
})

const actionRowStyle = css({
  display: 'flex',
  gap: '0.5rem',
  flexWrap: 'wrap',
  alignItems: 'center',
})

const inlineFormStyle = css({
  display: 'inline-flex',
  margin: 0,
})

const immutableNoticeStyle = css({
  padding: '0.75rem 0.9rem',
  marginBottom: '1rem',
  borderRadius: '6px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  fontSize: '0.86rem',
})

const cloneFormStyle = css({
  display: 'flex',
  gap: '0.5rem',
  flexWrap: 'wrap',
  alignItems: 'center',
  marginTop: '0.6rem',
})

const compactInputStyle = css({
  maxWidth: '13rem',
})

const formStackStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.75rem',
})

const twoColRowStyle = css({
  display: 'grid',
  gridTemplateColumns: '1fr 1fr',
  gap: '0.75rem',
})

const codeTextareaStyle = css({
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, monospace',
  fontSize: '0.8rem',
  lineHeight: 1.4,
})

const placeholderBoxStyle = css({
  padding: '0.65rem 0.8rem',
  borderRadius: '6px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
})

const schemaChipsStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.35rem',
  marginBottom: '0.45rem',
})
