import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  ClassNotationCatalogRow,
  ReportTemplateRow,
  ReportWorkflowTypeRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'

import { routes } from '../../../../routes.ts'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../theme.ts'
import {
  RailSectionNav,
  TwoColumnWorkspace,
  railCardHeaderStyle,
  railCardStyle,
  railCardTitleStyle,
  workspaceHeaderStyle,
  workspaceHeaderTitleRowStyle,
  workspaceSubtitleStyle,
  workspaceTitleStyle,
  type RailNavItem,
} from '../../../components/two-column-workspace.tsx'

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(12rem, 1fr))',
  gap: '0.75rem',
  marginBottom: '0.9rem',
})
const stackedFormStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.6rem' })
const inlineFormStyle = css({ display: 'inline-flex', gap: '0.4rem', flexWrap: 'wrap', alignItems: 'center' })
const labelStyle = css({ display: 'block', fontSize: '0.82rem', fontWeight: 600, marginBottom: '0.2rem' })
const inputStyle = css({
  width: '100%',
  padding: '0.4rem 0.6rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.88rem',
})
const metaTextStyle = css({ fontSize: '0.84rem', color: 'var(--muted)' })
const sectionBlockStyle = css({
  marginBottom: '1.1rem',
  padding: '0.9rem 1rem',
  border: '1px solid var(--line)',
  borderRadius: '8px',
  backgroundColor: 'var(--panel-subtle)',
})
const dividerFormStyle = css({
  marginTop: '1rem',
  paddingTop: '0.9rem',
  borderTop: '1px solid var(--line)',
})
const subHeadingStyle = css({ margin: '0 0 0.7rem', fontSize: '0.95rem', fontWeight: 700 })
const fullWidthButtonStyle = css({ width: '100%' })

export interface ChecklistTemplateVersionSummary {
  id: string
  versionNumber: number
  status: 'draft' | 'published' | 'retired'
  effectiveFrom: string | null
  changeSummary: string | null
  publishedAt: string | null
}

export interface ReportTemplateSectionItem {
  id: number
  code: string
  sectionNumber: string
  title: string
  description: string | null
  items: Array<{
    id: number
    itemNumber: number
    code: string | null
    content: string
    description: string | null
    breakdownTemplateNodeId: number | null
    requiredNotationId: number | null
    regReference: string | null
    isMandatory: boolean
    completionStage?: 'before_approval' | 'after_approval'
    sortOrder: number
    particulars?: Array<{
      id: number
      attrKey: string
      attrTitle: string
      dataType: string
      unit: string | null
      minValue: number | null
      maxValue: number | null
      isRequired: boolean
    }>
    conditions?: Array<{
      id: number
      conditionType: string
      conditionOperator: string
      conditionValue: string
      conditionGroup: number
    }>
  }>
}

export interface ReportTemplatesAdminPageProps {
  csrf: string
  role: string
  templates: ReportTemplateRow[]
  selectedTemplateCode: string | null
  templateVersions?: ChecklistTemplateVersionSummary[]
  activeVersion?: ChecklistTemplateVersionSummary | null
  selectedSections: ReportTemplateSectionItem[]
  workflowTypes: ReportWorkflowTypeRow[]
  surveyCatalog: SurveyAuditCatalogRow[]
  notations: ClassNotationCatalogRow[]
  message?: string
  error?: string
}

function templateStatusTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'published') return 'success'
  if (status === 'retired') return 'danger'
  return 'warn'
}

export function ReportTemplatesAdminPage(handle: Handle<ReportTemplatesAdminPageProps>) {
  return () => {
    let {
      csrf,
      templates,
      selectedTemplateCode,
      templateVersions = [],
      activeVersion = null,
      selectedSections,
      workflowTypes,
      surveyCatalog,
      notations,
      message,
      error,
    } = handle.props

    let selectedTemplate = templates.find((t) => t.code === selectedTemplateCode) ?? templates[0] ?? null
    let isDraftEditable = activeVersion ? activeVersion.status === 'draft' : true
    let hasDraftVersion = templateVersions.some((v) => v.status === 'draft')

    let templateNavItems: RailNavItem[] = templates.map((t) => ({
      key: t.code,
      label: t.code,
      subtext: t.name,
      href: `${routes.admin.reportTemplates.index.href()}?template=${encodeURIComponent(t.code)}`,
      active: selectedTemplate?.code === t.code,
      badge: { label: t.status, tone: templateStatusTone(t.status) },
    }))

    let header = (
      <header mix={[workspaceHeaderStyle]}>
        <div>
          <div mix={[workspaceHeaderTitleRowStyle]}>
            <h1 mix={[workspaceTitleStyle]}>Report Templates &amp; Workflow Types</h1>
            <span mix={[countPillStyle]}>{templates.length} templates · {workflowTypes.length} workflows</span>
          </div>
          <p mix={[workspaceSubtitleStyle]}>
            Configure workflow-type approval policies, checklist templates, sections, and breakdown-linked items. Unreferenced catalog records can be safely deleted.
          </p>
        </div>
        <div mix={[actionGroupStyle]}>
          <a href={routes.jobReports.worklist.href()} mix={[secondaryLinkButtonStyle]}>
            Report Worklist
          </a>
          <a href={routes.surveys.index.href()} mix={[secondaryLinkButtonStyle]}>
            Surveys
          </a>
        </div>
      </header>
    )

    let rail = (
      <>
        <RailSectionNav
          title="Template Directory"
          items={templateNavItems}
          headerRight={<span mix={[countPillStyle]}>{templates.length}</span>}
        />

        <section mix={[railCardStyle]}>
          <div mix={[railCardHeaderStyle]}>
            <h2 mix={[railCardTitleStyle]}>Create / Update Template</h2>
          </div>
          <form method="post" action={routes.admin.reportTemplates.templateUpsert.href()} mix={[stackedFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            <div>
              <label htmlFor="rt-code" mix={[labelStyle]}>Template Code *</label>
              <input id="rt-code" name="code" type="text" required placeholder="CLS-AS-02" mix={[inputStyle]} />
            </div>
            <div>
              <label htmlFor="rt-name" mix={[labelStyle]}>Template Name *</label>
              <input id="rt-name" name="name" type="text" required placeholder="Annual Class Survey Report" mix={[inputStyle]} />
            </div>
            <div>
              <label htmlFor="rt-cat" mix={[labelStyle]}>Survey Catalog *</label>
              <select id="rt-cat" name="survey_catalog_id" required mix={[inputStyle]}>
                {surveyCatalog.map((c) => (
                  <option key={c.id} value={String(c.id)}>{c.code} — {c.name}</option>
                ))}
              </select>
            </div>
            <div>
              <label htmlFor="rt-wf" mix={[labelStyle]}>Workflow Type</label>
              <select id="rt-wf" name="workflow_type_code" mix={[inputStyle]}>
                <option value="">— Any Workflow —</option>
                {workflowTypes.map((wf) => (
                  <option key={wf.code} value={wf.code}>{wf.code} — {wf.name}</option>
                ))}
              </select>
            </div>
            <div>
              <label htmlFor="rt-ver" mix={[labelStyle]}>Version</label>
              <input id="rt-ver" name="version" type="text" defaultValue="1.0" mix={[inputStyle]} />
            </div>
            <div>
              <label htmlFor="rt-desc" mix={[labelStyle]}>Description</label>
              <input id="rt-desc" name="description" type="text" placeholder="Optional notes" mix={[inputStyle]} />
            </div>
            <button type="submit" mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>Save Template</button>
          </form>
        </section>
      </>
    )

    return (
      <TwoColumnWorkspace
        documentTitle="Report Templates & Workflows · Admin · MMS"
        breadcrumbs={[
          { label: 'Home', href: routes.session.home.href() },
          { label: 'Admin' },
          { label: 'Report Templates & Workflows' },
        ]}
        header={header}
        message={message}
        error={error}
        rail={rail}
      >
        {selectedTemplate ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <div>
                <h2 mix={[sectionTitleStyle]}>
                  <span mix={[monoTextStyle]}>{selectedTemplate.code}</span> — {selectedTemplate.name}
                </h2>
                <div mix={[metaTextStyle]}>
                  v{selectedTemplate.version} · Workflow: <code mix={[monoTextStyle]}>{selectedTemplate.workflow_type_code ?? 'any'}</code>
                  {selectedTemplate.survey_catalog_name ? ` · ${selectedTemplate.survey_catalog_name}` : ''}
                </div>
              </div>
              <div mix={[inlineFormStyle]}>
                <span mix={[badgeToneStyles[templateStatusTone(selectedTemplate.status)]]}>{selectedTemplate.status}</span>
                {selectedTemplate.status !== 'published' ? (
                  <form method="post" action={routes.admin.reportTemplates.templateStatus.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="code" value={selectedTemplate.code} />
                    <input type="hidden" name="status" value="published" />
                    <button type="submit" mix={[compactSecondaryButtonStyle]}>Publish</button>
                  </form>
                ) : null}
                {selectedTemplate.status !== 'retired' ? (
                  <form method="post" action={routes.admin.reportTemplates.templateStatus.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="code" value={selectedTemplate.code} />
                    <input type="hidden" name="status" value="retired" />
                    <button type="submit" mix={[compactSecondaryButtonStyle]}>Retire</button>
                  </form>
                ) : null}
                <form method="post" action={routes.admin.reportTemplates.templateDelete.href()}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="code" value={selectedTemplate.code} />
                  <button type="submit" mix={[compactDangerButtonStyle]}>Delete</button>
                </form>
              </div>
            </div>

            {templateVersions.length > 0 ? (
              <div mix={[sectionBlockStyle]} style={{ marginBottom: '1rem' }}>
                <div mix={[sectionHeaderRowStyle]}>
                  <div mix={[inlineFormStyle]}>
                    <strong>Versions:</strong>
                    {templateVersions.map((v) => (
                      <a
                        key={v.id}
                        href={`${routes.admin.reportTemplates.index.href()}?template=${encodeURIComponent(selectedTemplate.code)}&version=${encodeURIComponent(v.id)}`}
                        mix={[activeVersion?.id === v.id ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
                      >
                        v{v.versionNumber} ({v.status})
                      </a>
                    ))}
                  </div>
                  <div mix={[inlineFormStyle]}>
                    {activeVersion && activeVersion.status === 'draft' ? (
                      <form method="post" action={routes.admin.reportTemplates.versionPublish.href()} mix={[inlineFormStyle]}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="template_code" value={selectedTemplate.code} />
                        <input type="hidden" name="version_id" value={activeVersion.id} />
                        <button type="submit" mix={[primaryLinkButtonStyle]}>Publish v{activeVersion.versionNumber}</button>
                      </form>
                    ) : null}
                    {activeVersion && activeVersion.status === 'published' ? (
                      <form method="post" action={routes.admin.reportTemplates.versionRetire.href()} mix={[inlineFormStyle]}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="template_code" value={selectedTemplate.code} />
                        <input type="hidden" name="version_id" value={activeVersion.id} />
                        <button type="submit" mix={[compactDangerButtonStyle]}>Retire v{activeVersion.versionNumber}</button>
                      </form>
                    ) : null}
                    {activeVersion && activeVersion.status !== 'draft' && !hasDraftVersion ? (
                      <form method="post" action={routes.admin.reportTemplates.versionClone.href()} mix={[inlineFormStyle]}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="template_code" value={selectedTemplate.code} />
                        <input type="hidden" name="source_version_id" value={activeVersion.id} />
                        <button type="submit" mix={[compactSecondaryButtonStyle]}>Clone to New Draft</button>
                      </form>
                    ) : null}
                  </div>
                </div>
                {activeVersion && !isDraftEditable ? (
                  <p mix={[metaTextStyle]} style={{ margin: '0.45rem 0 0' }}>
                    Version v{activeVersion.versionNumber} is <strong>{activeVersion.status}</strong> and immutable.
                    {hasDraftVersion
                      ? ' Switch to the Draft version above to edit sections, items, particulars, or applicability rules.'
                      : ' Click "Clone to New Draft" to create an editable next version.'}
                  </p>
                ) : null}
              </div>
            ) : null}

            {selectedSections.length === 0 ? (
              <div mix={[emptyStateStyle]}>No sections defined on this template version yet.</div>
            ) : (
              selectedSections.map((sec) => (
                <div key={sec.id} mix={[sectionBlockStyle]}>
                  <div mix={[sectionHeaderRowStyle]}>
                    <div>
                      <strong>Section {sec.sectionNumber}: {sec.title}</strong>{' '}
                      <span mix={[monoTextStyle]}>({sec.code})</span>
                    </div>
                    {isDraftEditable ? (
                      <form method="post" action={routes.admin.reportTemplates.sectionDelete.href()}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="template_code" value={selectedTemplate.code} />
                        <input type="hidden" name="section_id" value={String(sec.id)} />
                        <button type="submit" mix={[compactDangerButtonStyle]}>Delete Section</button>
                      </form>
                    ) : null}
                  </div>

                  {sec.items.length > 0 ? (
                    <div mix={[tableRegionStyle]}>
                      <table mix={[dataTableStyle]}>
                        <thead mix={[tableHeadStyle]}>
                          <tr>
                            <th mix={[tableThStyle]}>#</th>
                            <th mix={[tableThStyle]}>Code</th>
                            <th mix={[tableThStyle]}>Checklist Content, Particulars &amp; Applicability Rules</th>
                            <th mix={[tableThStyle]}>Rule Ref</th>
                            <th mix={[tableThStyle]}>Mandatory</th>
                            <th mix={[tableThStyle]}>Actions</th>
                          </tr>
                        </thead>
                        <tbody>
                          {sec.items.map((it) => (
                            <tr key={it.id} mix={[tableTrStyle]}>
                              <td mix={[tableTdStyle, monoTextStyle]}>{it.itemNumber}</td>
                              <td mix={[tableTdStyle, monoTextStyle]}>{it.code ?? '—'}</td>
                              <td mix={[tableTdStyle]}>
                                <div>{it.content}</div>
                                {(it.particulars ?? []).length > 0 ? (
                                  <div style={{ marginTop: '0.35rem', display: 'flex', flexWrap: 'wrap', gap: '0.3rem' }}>
                                    {(it.particulars ?? []).map((pt) => (
                                      <span key={pt.id} mix={[badgeToneStyles.info]} style={{ fontSize: '0.76rem' }}>
                                        {pt.attrTitle} ({pt.dataType}{pt.unit ? `, ${pt.unit}` : ''})
                                        {isDraftEditable ? (
                                          <form method="post" action={routes.admin.reportTemplates.particularDelete.href()} style={{ display: 'inline', marginLeft: '0.25rem' }}>
                                            <input type="hidden" name="_csrf" value={csrf} />
                                            <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                            {activeVersion ? <input type="hidden" name="version_id" value={activeVersion.id} /> : null}
                                            <input type="hidden" name="particular_id" value={String(pt.id)} />
                                            <button type="submit" style={{ background: 'none', border: 'none', cursor: 'pointer', padding: 0 }}>×</button>
                                          </form>
                                        ) : null}
                                      </span>
                                    ))}
                                  </div>
                                ) : null}
                                {(it.conditions ?? []).length > 0 ? (
                                  <div style={{ marginTop: '0.35rem', display: 'flex', flexWrap: 'wrap', gap: '0.3rem' }}>
                                    {(it.conditions ?? []).map((cond) => (
                                      <span key={cond.id} mix={[badgeToneStyles.warn]} style={{ fontSize: '0.76rem' }}>
                                        Rule G{cond.conditionGroup}: {cond.conditionType} {cond.conditionOperator} {cond.conditionValue}
                                        {isDraftEditable ? (
                                          <form method="post" action={routes.admin.reportTemplates.conditionDelete.href()} style={{ display: 'inline', marginLeft: '0.25rem' }}>
                                            <input type="hidden" name="_csrf" value={csrf} />
                                            <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                            {activeVersion ? <input type="hidden" name="version_id" value={activeVersion.id} /> : null}
                                            <input type="hidden" name="condition_id" value={String(cond.id)} />
                                            <button type="submit" style={{ background: 'none', border: 'none', cursor: 'pointer', padding: 0 }}>×</button>
                                          </form>
                                        ) : null}
                                      </span>
                                    ))}
                                  </div>
                                ) : null}
                                {isDraftEditable ? (
                                  <div style={{ marginTop: '0.4rem', display: 'flex', flexDirection: 'column', gap: '0.3rem' }}>
                                    <form method="post" action={routes.admin.reportTemplates.conditionUpsert.href()} mix={[inlineFormStyle]}>
                                      <input type="hidden" name="_csrf" value={csrf} />
                                      <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                      {activeVersion ? <input type="hidden" name="version_id" value={activeVersion.id} /> : null}
                                      <input type="hidden" name="checklist_item_id" value={String(it.id)} />
                                      <select name="condition_type" mix={[inputStyle]} style={{ width: 'auto', fontSize: '0.78rem', padding: '0.2rem 0.4rem' }}>
                                        <option value="flag_code">flag_code</option>
                                        <option value="vessel_type_iacs">vessel_type_iacs</option>
                                        <option value="vessel_type_mms">vessel_type_mms</option>
                                        <option value="notation_code">notation_code</option>
                                        <option value="gt_gte">gt_gte</option>
                                        <option value="gt_lt">gt_lt</option>
                                        <option value="length_gte">length_gte</option>
                                        <option value="keel_laid_on_or_after">keel_laid_on_or_after</option>
                                        <option value="space_type">space_type</option>
                                      </select>
                                      <input name="condition_value" type="text" required placeholder="e.g. PA or BC" mix={[inputStyle]} style={{ width: '7rem', fontSize: '0.78rem', padding: '0.2rem 0.4rem' }} />
                                      <button type="submit" mix={[compactSecondaryButtonStyle]}>+ Rule</button>
                                    </form>
                                  </div>
                                ) : null}
                              </td>
                              <td mix={[tableTdStyle, monoTextStyle]}>{it.regReference ?? '—'}</td>
                              <td mix={[tableTdStyle]}>
                                {it.isMandatory ? 'Yes' : 'No'}
                                {it.completionStage === 'after_approval' ? (
                                  <div><span mix={[badgeToneStyles.warn]}>After Approval</span></div>
                                ) : null}
                              </td>
                              <td mix={[tableTdStyle]}>
                                {isDraftEditable ? (
                                  <form method="post" action={routes.admin.reportTemplates.itemDelete.href()}>
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                    <input type="hidden" name="item_id" value={String(it.id)} />
                                    <button type="submit" mix={[compactDangerButtonStyle]}>Delete</button>
                                  </form>
                                ) : (
                                  <span mix={[metaTextStyle]}>Locked</span>
                                )}
                              </td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  ) : (
                    <p mix={[metaTextStyle]}>No items in this section yet.</p>
                  )}

                  {isDraftEditable ? (
                    <form method="post" action={routes.admin.reportTemplates.itemUpsert.href()} mix={[dividerFormStyle]}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="template_code" value={selectedTemplate.code} />
                      <input type="hidden" name="section_id" value={String(sec.id)} />
                      <div mix={[formGridStyle]}>
                        <div>
                          <label mix={[labelStyle]}>Item # *</label>
                          <input name="item_number" type="number" min="1" required defaultValue={String(sec.items.length + 1)} mix={[inputStyle]} />
                        </div>
                        <div>
                          <label mix={[labelStyle]}>Item Code</label>
                          <input name="code" type="text" placeholder="HULL-01" mix={[inputStyle]} />
                        </div>
                        <div>
                          <label mix={[labelStyle]}>Content *</label>
                          <input name="content" type="text" required placeholder="Inspect hatch covers and coamings" mix={[inputStyle]} />
                        </div>
                        <div>
                          <label mix={[labelStyle]}>Required Notation</label>
                          <select name="required_notation_id" mix={[inputStyle]}>
                            <option value="">— Any Vessel —</option>
                            {notations.map((n) => (
                              <option key={n.id} value={String(n.id)}>{n.notation_code}</option>
                            ))}
                          </select>
                        </div>
                        <div>
                          <label mix={[labelStyle]}>Reg Reference</label>
                          <input name="reg_reference" type="text" placeholder="IACS UR Z7" mix={[inputStyle]} />
                        </div>
                        <div>
                          <label mix={[labelStyle]}>Completion Stage</label>
                          <select name="completion_stage" mix={[inputStyle]}>
                            <option value="before_approval">Before Approval</option>
                            <option value="after_approval">After Approval</option>
                          </select>
                        </div>
                      </div>
                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Add Item</button>
                    </form>
                  ) : null}
                </div>
              ))
            )}

            {isDraftEditable ? (
              <form method="post" action={routes.admin.reportTemplates.sectionUpsert.href()} mix={[dividerFormStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="report_template_code" value={selectedTemplate.code} />
                {activeVersion ? <input type="hidden" name="template_version_id" value={activeVersion.id} /> : null}
                <h3 mix={[subHeadingStyle]}>Add Section to {selectedTemplate.code}</h3>
              <div mix={[formGridStyle]}>
                <div>
                  <label htmlFor="sec-code" mix={[labelStyle]}>Section Code *</label>
                  <input id="sec-code" name="code" type="text" required placeholder="HULL" mix={[inputStyle]} />
                </div>
                <div>
                  <label htmlFor="sec-num" mix={[labelStyle]}>Section No. *</label>
                  <input id="sec-num" name="section_number" type="text" required placeholder="1" mix={[inputStyle]} />
                </div>
                <div>
                  <label htmlFor="sec-title" mix={[labelStyle]}>Section Title *</label>
                  <input id="sec-title" name="title" type="text" required placeholder="Hull Structure & Holds" mix={[inputStyle]} />
                </div>
                <div>
                  <label htmlFor="sec-desc" mix={[labelStyle]}>Description</label>
                  <input id="sec-desc" name="description" type="text" mix={[inputStyle]} />
                </div>
              </div>
                <button type="submit" mix={[primaryLinkButtonStyle]}>Add Section</button>
              </form>
            ) : null}
          </section>
        ) : (
          <section mix={[panelCardStyle]}>
            <div mix={[emptyStateStyle]}>No report templates defined yet. Create one from the left panel.</div>
          </section>
        )}

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Report Workflow Types</h2>
            <span mix={[countPillStyle]}>{workflowTypes.length}</span>
          </div>

          <div mix={[tableRegionStyle]}>
            <table mix={[dataTableStyle]}>
              <thead mix={[tableHeadStyle]}>
                <tr>
                  <th mix={[tableThStyle]}>Code</th>
                  <th mix={[tableThStyle]}>Name</th>
                  <th mix={[tableThStyle]}>Job Type</th>
                  <th mix={[tableThStyle]}>Countersign</th>
                  <th mix={[tableThStyle]}>Review</th>
                  <th mix={[tableThStyle]}>Release Action</th>
                  <th mix={[tableThStyle]}>KPI Days</th>
                  <th mix={[tableThStyle]}>Actions</th>
                </tr>
              </thead>
              <tbody>
                {workflowTypes.map((wf) => (
                  <tr key={wf.code} mix={[tableTrStyle]}>
                    <td mix={[tableTdStyle, monoTextStyle]}><strong>{wf.code}</strong></td>
                    <td mix={[tableTdStyle]}>{wf.name}</td>
                    <td mix={[tableTdStyle, monoTextStyle]}>{wf.job_type}</td>
                    <td mix={[tableTdStyle]}>{wf.countersign_policy}</td>
                    <td mix={[tableTdStyle]}>{wf.review_policy}</td>
                    <td mix={[tableTdStyle, monoTextStyle]}>{wf.release_action_code}</td>
                    <td mix={[tableTdStyle]}>{wf.submit_deadline_days ?? '—'}</td>
                    <td mix={[tableTdStyle]}>
                      <form method="post" action={routes.admin.reportTemplates.workflowDelete.href()}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="code" value={wf.code} />
                        <button type="submit" mix={[compactDangerButtonStyle]}>Delete</button>
                      </form>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          <form method="post" action={routes.admin.reportTemplates.workflowUpsert.href()} mix={[dividerFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            <h3 mix={[subHeadingStyle]}>Create / Update Workflow Type</h3>
            <div mix={[formGridStyle]}>
              <div>
                <label htmlFor="wf-code" mix={[labelStyle]}>Code *</label>
                <input id="wf-code" name="code" type="text" required placeholder="custom_survey" mix={[inputStyle]} />
              </div>
              <div>
                <label htmlFor="wf-name" mix={[labelStyle]}>Name *</label>
                <input id="wf-name" name="name" type="text" required placeholder="Custom Survey Report" mix={[inputStyle]} />
              </div>
              <div>
                <label htmlFor="wf-jtype" mix={[labelStyle]}>Job Type *</label>
                <select id="wf-jtype" name="job_type" mix={[inputStyle]}>
                  <option value="survey">survey</option>
                  <option value="audit">audit</option>
                  <option value="mc_testing">mc_testing</option>
                  <option value="newbuilding">newbuilding</option>
                  <option value="pac">pac</option>
                </select>
              </div>
              <div>
                <label htmlFor="wf-cs" mix={[labelStyle]}>Countersign Policy *</label>
                <select id="wf-cs" name="countersign_policy" mix={[inputStyle]}>
                  <option value="if_lead_lacks_release">if_lead_lacks_release</option>
                  <option value="always">always</option>
                  <option value="never">never</option>
                </select>
              </div>
              <div>
                <label htmlFor="wf-rev" mix={[labelStyle]}>Review Policy *</label>
                <select id="wf-rev" name="review_policy" mix={[inputStyle]}>
                  <option value="mandatory">mandatory</option>
                  <option value="optional">optional</option>
                </select>
              </div>
              <div>
                <label htmlFor="wf-rel" mix={[labelStyle]}>Release Action Code *</label>
                <input id="wf-rel" name="release_action_code" type="text" required defaultValue="survey.report.release" mix={[inputStyle]} />
              </div>
              <div>
                <label htmlFor="wf-days" mix={[labelStyle]}>Submit Deadline (Days)</label>
                <input id="wf-days" name="submit_deadline_days" type="number" min="1" defaultValue="14" mix={[inputStyle]} />
              </div>
            </div>
            <button type="submit" mix={[primaryLinkButtonStyle]}>Save Workflow Type</button>
          </form>
        </section>
      </TwoColumnWorkspace>
    )
  }
}
