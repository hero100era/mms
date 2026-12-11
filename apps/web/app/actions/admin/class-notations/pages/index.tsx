import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  ClassNotationCatalogRow,
  ClassNotationParameterRow,
  ClassNotationSurveyRequirementRow,
  NotationCompatibilityRow,
  NotationGroupRenderingRow,
  NotationGroupRow,
  QualificationRow,
  SurveyAuditCatalogRow,
  VesselTypeRow,
} from '@mms/pgrst-client'

import { Document } from '../../../document.tsx'
import {
  alertBannerStyle,
  breadcrumbNavStyle,
  compactActionLinkStyle,
  dataTableStyle,
  emptyStateStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
  successBannerStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  subMetaStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../theme.ts'
import { routes } from '../../../../routes.ts'

export type ClassNotationAdminTab = 'notations' | 'compatibility' | 'rendering'

export interface ClassNotationsAdminPageProps {
  csrf: string
  role: string
  activeTab: ClassNotationAdminTab
  groups: NotationGroupRow[]
  renderings: NotationGroupRenderingRow[]
  notations: ClassNotationCatalogRow[]
  parameters: ClassNotationParameterRow[]
  surveyRequirements: ClassNotationSurveyRequirementRow[]
  compatibilities: NotationCompatibilityRow[]
  vesselTypesMms: VesselTypeRow[]
  surveyCatalog: SurveyAuditCatalogRow[]
  qualifications: QualificationRow[]
  editNotationId?: number
  message?: string
  error?: string
}

const tabBarStyle = css({
  display: 'flex',
  gap: '0.5rem',
  flexWrap: 'wrap',
  borderBottom: '1px solid var(--line)',
  paddingBottom: '0.5rem',
})

const tabLinkStyle = css({
  padding: '0.45rem 0.9rem',
  borderRadius: '7px',
  textDecoration: 'none',
  fontWeight: 600,
  fontSize: '0.9rem',
  color: 'var(--muted)',
  border: '1px solid transparent',
  '&:hover': { backgroundColor: 'var(--panel-subtle)', color: 'var(--ink)' },
})

const tabActiveStyle = css({
  padding: '0.45rem 0.9rem',
  borderRadius: '7px',
  textDecoration: 'none',
  fontWeight: 700,
  fontSize: '0.9rem',
  backgroundColor: 'var(--ink)',
  color: 'var(--panel)',
})

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(12rem, 1fr))',
  gap: '0.75rem',
  alignItems: 'end',
})

const fieldStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.25rem' })
const labelStyle = css({ fontSize: '0.8rem', fontWeight: 600, color: 'var(--muted)' })
const inputStyle = css({
  minBlockSize: '36px',
  padding: '0.4rem 0.6rem',
  border: '1px solid var(--line-strong)',
  borderRadius: '6px',
  fontSize: '0.9rem',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
})
const submitBtnStyle = css({
  minBlockSize: '36px',
  padding: '0.45rem 1rem',
  backgroundColor: 'var(--ink)',
  color: 'var(--panel)',
  border: 'none',
  borderRadius: '6px',
  fontWeight: 600,
  fontSize: '0.88rem',
  cursor: 'pointer',
})
const dangerBtnStyle = css({
  padding: '0.25rem 0.55rem',
  backgroundColor: 'transparent',
  color: '#b42318',
  border: '1px solid #fecdca',
  borderRadius: '5px',
  fontSize: '0.8rem',
  fontWeight: 600,
  cursor: 'pointer',
})
const chipStyle = css({
  display: 'inline-block',
  padding: '0.12rem 0.45rem',
  borderRadius: '999px',
  fontSize: '0.75rem',
  fontWeight: 600,
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
})

export function ClassNotationsAdminPage(handle: Handle<ClassNotationsAdminPageProps>) {
  return () => {
    let {
      csrf,
      activeTab,
      groups,
      renderings,
      notations,
      parameters,
      surveyRequirements,
      compatibilities,
      vesselTypesMms,
      surveyCatalog,
      qualifications,
      editNotationId,
      message,
      error,
    } = handle.props

    let editingNotation =
      editNotationId != null ? notations.find((n) => n.id === editNotationId) : undefined
    let editingParams = editingNotation
      ? parameters.filter((p) => p.notation_id === editingNotation!.id)
      : []
    let editingSurveyReqs = editingNotation
      ? surveyRequirements.filter((sr) => sr.notation_id === editingNotation!.id)
      : []

    let baseHref = routes.admin.classNotations.index.href()

    // Build sample composed string preview for Tab 3 (Rendering)
    let activeRenderings = renderings.filter((r) => r.is_active)
    let renderingByGroup = new Map(renderings.map((r) => [r.group_id, r]))
    let activeRenderingByGroup = new Map(activeRenderings.map((r) => [r.group_id, r]))
    let sampleGroups = groups
      .filter((g) => g.is_active)
      .map((g) => {
        let ov = activeRenderingByGroup.get(g.id)
        let sampleTokens = notations
          .filter((n) => n.group_id === g.id && n.is_active)
          .slice(0, 2)
          .map((n) => n.notation_symbol || n.notation_code)
        return {
          group: g,
          order: ov?.display_order ?? g.display_order,
          sepBefore: ov?.separator_before ?? g.separator_before ?? ' ',
          sepWithin: ov?.separator_within ?? g.separator_within ?? ', ',
          prefix: ov?.prefix ?? '',
          suffix: ov?.suffix ?? '',
          tokens: sampleTokens,
        }
      })
      .filter((item) => item.tokens.length > 0)
      .sort((a, b) => a.order - b.order)

    let sampleComposed = sampleGroups.reduce((acc, item, idx) => {
      let chunk = `${item.prefix}${item.tokens.join(item.sepWithin)}${item.suffix}`
      return idx === 0 ? chunk : `${acc}${item.sepBefore}${chunk}`
    }, '')

    return (
      <Document title="Class Notations Catalogue | MMS">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.ships.index.href()}>Fleet Vessels</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">Class Notations Catalogue</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Class Notations Catalogue</h1>
              <p mix={heroSubtitleStyle}>
                Manage MMS classification notations, typed parameters, compatibility rules, periodic survey links, and group rendering.
              </p>
            </div>
          </header>

          {message ? (
            <p role="status" mix={successBannerStyle}>{message}</p>
          ) : null}
          {error ? (
            <p role="alert" mix={alertBannerStyle}>{error}</p>
          ) : null}

          <nav aria-label="Catalogue sections" mix={tabBarStyle}>
            <a
              href={`${baseHref}?tab=notations`}
              mix={activeTab === 'notations' ? tabActiveStyle : tabLinkStyle}
            >
              Notations ({notations.length})
            </a>
            <a
              href={`${baseHref}?tab=compatibility`}
              mix={activeTab === 'compatibility' ? tabActiveStyle : tabLinkStyle}
            >
              Compatibility Rules ({compatibilities.length})
            </a>
            <a
              href={`${baseHref}?tab=rendering`}
              mix={activeTab === 'rendering' ? tabActiveStyle : tabLinkStyle}
            >
              Groups &amp; Rendering ({groups.length})
            </a>
          </nav>

          {activeTab === 'notations' ? (
            <>
              <section id="notation-editor" aria-labelledby="notation-editor-heading" mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 id="notation-editor-heading" mix={sectionTitleStyle}>
                    {editingNotation
                      ? `Edit Notation: ${editingNotation.notation_code}`
                      : 'Add New Class Notation'}
                  </h2>
                  {editingNotation ? (
                    <a href={`${baseHref}?tab=notations`} mix={secondaryLinkButtonStyle}>
                      Cancel Edit
                    </a>
                  ) : null}
                </div>

                <form method="post" action={routes.admin.classNotations.notationUpsert.href()}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  {editingNotation ? (
                    <>
                      <input type="hidden" name="id" value={String(editingNotation.id)} />
                      <input type="hidden" name="expected_row_version" value={String(editingNotation.row_version)} />
                    </>
                  ) : null}

                  <div mix={formGridStyle}>

                    <div mix={fieldStyle}>
                      <label htmlFor="cn-group" mix={labelStyle}>Notation Group *</label>
                      <select id="cn-group" name="group_id" required mix={inputStyle}>
                        {groups.map((g) => (
                          <option key={g.id} value={String(g.id)} selected={editingNotation?.group_id === g.id}>
                            {g.group_code} — {g.group_name}
                          </option>
                        ))}
                      </select>
                    </div>

                    <div mix={fieldStyle}>
                      <label htmlFor="cn-code" mix={labelStyle}>Notation Code *</label>
                      <input
                        id="cn-code"
                        name="notation_code"
                        required
                        defaultValue={editingNotation?.notation_code ?? ''}
                        placeholder="e.g. UMS, ICE, DP"
                        mix={inputStyle}
                      />
                    </div>

                    <div mix={fieldStyle}>
                      <label htmlFor="cn-symbol" mix={labelStyle}>Display Symbol</label>
                      <input
                        id="cn-symbol"
                        name="notation_symbol"
                        defaultValue={editingNotation?.notation_symbol ?? ''}
                        placeholder="e.g. ★, +LMC, Ice Class {grade}"
                        mix={inputStyle}
                      />
                    </div>

                    <div mix={fieldStyle}>
                      <label htmlFor="cn-name" mix={labelStyle}>Notation Name *</label>
                      <input
                        id="cn-name"
                        name="notation_name"
                        required
                        defaultValue={editingNotation?.notation_name ?? ''}
                        placeholder="Unattended Machinery Space"
                        mix={inputStyle}
                      />
                    </div>

                    <div mix={fieldStyle}>
                      <label htmlFor="cn-rule-ref" mix={labelStyle}>Rule Reference</label>
                      <input
                        id="cn-rule-ref"
                        name="rule_reference"
                        defaultValue={editingNotation?.rule_reference ?? ''}
                        placeholder="e.g. MMS Rules Pt.6 Ch.1"
                        mix={inputStyle}
                      />
                    </div>

                    <div mix={fieldStyle}>
                      <label htmlFor="cn-param-tpl" mix={labelStyle}>Parameter Template</label>
                      <input
                        id="cn-param-tpl"
                        name="parameter_template"
                        defaultValue={editingNotation?.parameter_template ?? ''}
                        placeholder="e.g. DP({class_level})"
                        mix={inputStyle}
                      />
                    </div>

                    <div mix={fieldStyle}>
                      <label htmlFor="cn-qual" mix={labelStyle}>Required Surveyor Qualification</label>
                      <select id="cn-qual" name="required_qualification_code" mix={inputStyle}>
                        <option value="">None (standard authority)</option>
                        {qualifications.map((q) => (
                          <option
                            key={q.code}
                            value={q.code}
                            selected={editingNotation?.required_qualification_code === q.code}
                          >
                            {q.code} — {q.name}
                          </option>
                        ))}
                      </select>
                    </div>

                    <div mix={fieldStyle}>
                      <label htmlFor="cn-order" mix={labelStyle}>Display Order</label>
                      <input
                        id="cn-order"
                        name="display_order"
                        type="number"
                        defaultValue={String(editingNotation?.display_order ?? 10)}
                        mix={inputStyle}
                      />
                    </div>
                  </div>

                  <div style={{ display: 'flex', gap: '1.25rem', flexWrap: 'wrap', marginTop: '0.75rem' }}>
                    <label style={{ display: 'flex', gap: '0.4rem', alignItems: 'center', fontSize: '0.88rem' }}>
                      <input
                        type="checkbox"
                        name="is_parameterized"
                        value="true"
                        checked={Boolean(editingNotation?.is_parameterized)}
                      />
                      Parameterized notation
                    </label>
                    <label style={{ display: 'flex', gap: '0.4rem', alignItems: 'center', fontSize: '0.88rem' }}>
                      <input
                        type="checkbox"
                        name="requires_design_review"
                        value="true"
                        checked={Boolean(editingNotation?.requires_design_review)}
                      />
                      Requires design review
                    </label>
                    <label style={{ display: 'flex', gap: '0.4rem', alignItems: 'center', fontSize: '0.88rem' }}>
                      <input
                        type="checkbox"
                        name="requires_assignment_survey"
                        value="true"
                        checked={editingNotation ? editingNotation.requires_assignment_survey : true}
                      />
                      Requires assignment survey
                    </label>
                    <label style={{ display: 'flex', gap: '0.4rem', alignItems: 'center', fontSize: '0.88rem' }}>
                      <input
                        type="checkbox"
                        name="is_active"
                        value="true"
                        checked={editingNotation ? editingNotation.is_active : true}
                      />
                      Active
                    </label>
                  </div>

                  <div style={{ marginTop: '0.75rem' }}>
                    <span mix={labelStyle}>Applicable Vessel Types (leave all unchecked for all types):</span>
                    <div style={{ display: 'flex', gap: '0.85rem', flexWrap: 'wrap', marginTop: '0.35rem' }}>
                      {vesselTypesMms.map((vt) => (
                        <label key={vt.code} style={{ display: 'flex', gap: '0.3rem', alignItems: 'center', fontSize: '0.84rem' }}>
                          <input
                            type="checkbox"
                            name="ship_type_codes"
                            value={vt.code}
                            checked={Boolean(editingNotation?.ship_type_codes?.includes(vt.code))}
                          />
                          {vt.code} ({vt.name})
                        </label>
                      ))}
                    </div>
                  </div>

                  <div style={{ marginTop: '0.75rem' }}>
                    <label htmlFor="cn-desc" mix={labelStyle}>Description</label>
                    <input
                      id="cn-desc"
                      name="description"
                      defaultValue={editingNotation?.description ?? ''}
                      style={{ width: '100%' }}
                      mix={inputStyle}
                    />
                  </div>

                  <div style={{ marginTop: '0.85rem' }}>
                    <button type="submit" mix={submitBtnStyle}>
                      {editingNotation ? 'Save Notation Changes' : 'Create Class Notation'}
                    </button>
                  </div>
                </form>
              </section>

              {editingNotation ? (
                <section aria-label="Notation parameters and survey requirements" mix={panelCardStyle}>
                  <h3 mix={sectionTitleStyle}>
                    Parameters for {editingNotation.notation_code} ({editingParams.length})
                  </h3>
                  <form method="post" action={routes.admin.classNotations.paramUpsert.href()} style={{ marginBottom: '1rem' }}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="notation_id" value={String(editingNotation.id)} />
                    <div mix={formGridStyle}>
                      <div mix={fieldStyle}>
                        <label htmlFor="p-key" mix={labelStyle}>Param Key *</label>
                        <input id="p-key" name="param_key" required placeholder="e.g. grade" mix={inputStyle} />
                      </div>
                      <div mix={fieldStyle}>
                        <label htmlFor="p-label" mix={labelStyle}>Label *</label>
                        <input id="p-label" name="label" required placeholder="Ice Class Grade" mix={inputStyle} />
                      </div>
                      <div mix={fieldStyle}>
                        <label htmlFor="p-type" mix={labelStyle}>Data Type</label>
                        <select id="p-type" name="data_type" mix={inputStyle}>
                          <option value="text">text</option>
                          <option value="integer">integer</option>
                          <option value="decimal">decimal</option>
                          <option value="selection">selection</option>
                          <option value="boolean">boolean</option>
                          <option value="date">date</option>
                        </select>
                      </div>
                      <div mix={fieldStyle}>
                        <label htmlFor="p-allowed" mix={labelStyle}>Allowed Values (comma-sep)</label>
                        <input id="p-allowed" name="allowed_values" placeholder="1AS,1A,1B,1C" mix={inputStyle} />
                      </div>
                      <div mix={fieldStyle}>
                        <label htmlFor="p-unit" mix={labelStyle}>Unit</label>
                        <input id="p-unit" name="unit" placeholder="nm / kW" mix={inputStyle} />
                      </div>
                      <div mix={fieldStyle}>
                        <label htmlFor="p-def" mix={labelStyle}>Default</label>
                        <input id="p-def" name="default_value" mix={inputStyle} />
                      </div>
                      <div>
                        <button type="submit" mix={submitBtnStyle}>Add Parameter</button>
                      </div>
                    </div>
                  </form>

                  {editingParams.length > 0 ? (
                    <div mix={tableRegionStyle}>
                      <table mix={dataTableStyle}>
                        <thead mix={tableHeadStyle}>
                          <tr>
                            <th mix={tableThStyle}>Key</th>
                            <th mix={tableThStyle}>Label</th>
                            <th mix={tableThStyle}>Type</th>
                            <th mix={tableThStyle}>Constraints</th>
                            <th mix={tableThStyle}>Action</th>
                          </tr>
                        </thead>
                        <tbody>
                          {editingParams.map((p) => (
                            <tr key={p.id} mix={tableTrStyle}>
                              <td mix={tableTdBoldStyle}><span mix={monoTextStyle}>{p.param_key}</span></td>
                              <td mix={tableTdStyle}>{p.label}</td>
                              <td mix={tableTdStyle}>{p.data_type}{p.unit ? ` (${p.unit})` : ''}</td>
                              <td mix={tableTdStyle}>
                                {p.allowed_values?.length ? `Values: ${p.allowed_values.join(', ')}` : ''}
                                {p.min_value != null || p.max_value != null ? ` Range: ${p.min_value ?? '—'}..${p.max_value ?? '—'}` : ''}
                                {p.default_value ? ` Default: ${p.default_value}` : ''}
                              </td>
                              <td mix={tableTdStyle}>
                                <form method="post" action={routes.admin.classNotations.paramDelete.href()}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="parameter_id" value={String(p.id)} />
                                  <input type="hidden" name="notation_id" value={String(editingNotation!.id)} />
                                  <button type="submit" mix={dangerBtnStyle}>Remove</button>
                                </form>
                              </td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  ) : (
                    <p mix={subMetaStyle}>No parameters defined for this notation.</p>
                  )}

                  <h3 mix={sectionTitleStyle} style={{ marginTop: '1.5rem' }}>
                    Linked Periodic Survey Requirements ({editingSurveyReqs.length})
                  </h3>
                  <form method="post" action={routes.admin.classNotations.surveyReqUpsert.href()} style={{ marginBottom: '1rem' }}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="notation_id" value={String(editingNotation.id)} />
                    <div mix={formGridStyle}>
                      <div mix={fieldStyle}>
                        <label htmlFor="sr-cat" mix={labelStyle}>Survey Catalog Item *</label>
                        <select id="sr-cat" name="survey_catalog_id" required mix={inputStyle}>
                          {surveyCatalog.map((sc) => (
                            <option key={sc.id} value={String(sc.id)}>
                              {sc.code} — {sc.name}
                            </option>
                          ))}
                        </select>
                      </div>
                      <div mix={fieldStyle}>
                        <label htmlFor="sr-period" mix={labelStyle}>Period (months)</label>
                        <input id="sr-period" name="period_months" type="number" min="1" placeholder="12 or 60" mix={inputStyle} />
                      </div>
                      <div mix={fieldStyle}>
                        <label htmlFor="sr-remarks" mix={labelStyle}>Remarks</label>
                        <input id="sr-remarks" name="remarks" mix={inputStyle} />
                      </div>
                      <div>
                        <button type="submit" mix={submitBtnStyle}>Link Survey</button>
                      </div>
                    </div>
                  </form>

                  {editingSurveyReqs.length > 0 ? (
                    <div mix={tableRegionStyle}>
                      <table mix={dataTableStyle}>
                        <thead mix={tableHeadStyle}>
                          <tr>
                            <th mix={tableThStyle}>Survey Code</th>
                            <th mix={tableThStyle}>Survey Name</th>
                            <th mix={tableThStyle}>Period</th>
                            <th mix={tableThStyle}>Action</th>
                          </tr>
                        </thead>
                        <tbody>
                          {editingSurveyReqs.map((sr) => (
                            <tr key={sr.id} mix={tableTrStyle}>
                              <td mix={tableTdBoldStyle}><span mix={monoTextStyle}>{sr.survey_catalog_code}</span></td>
                              <td mix={tableTdStyle}>{sr.survey_catalog_name}</td>
                              <td mix={tableTdStyle}>{sr.period_months ? `${sr.period_months} mo` : 'Catalog default'}</td>
                              <td mix={tableTdStyle}>
                                <form method="post" action={routes.admin.classNotations.surveyReqDelete.href()}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="id" value={String(sr.id)} />
                                  <input type="hidden" name="notation_id" value={String(editingNotation!.id)} />
                                  <button type="submit" mix={dangerBtnStyle}>Unlink</button>
                                </form>
                              </td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  ) : (
                    <p mix={subMetaStyle}>No linked periodic surveys.</p>
                  )}
                </section>
              ) : null}

              <section aria-label="Class notations list" mix={panelCardStyle}>
                <h2 mix={sectionTitleStyle}>Registered Class Notations ({notations.length})</h2>
                {notations.length === 0 ? (
                  <p mix={emptyStateStyle}>No class notations registered yet.</p>
                ) : (
                  <div mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>Group</th>
                          <th mix={tableThStyle}>Code / Symbol</th>
                          <th mix={tableThStyle}>Name &amp; Rule Ref</th>
                          <th mix={tableThStyle}>Config</th>
                          <th mix={tableThStyle}>Status</th>
                          <th mix={tableThStyle}>Action</th>
                        </tr>
                      </thead>
                      <tbody>
                        {notations.map((n) => (
                          <tr key={n.id} mix={tableTrStyle}>
                            <td mix={tableTdStyle}>{n.group_code}</td>
                            <td mix={tableTdBoldStyle}>
                              <span mix={monoTextStyle}>{n.notation_symbol ?? n.notation_code}</span>
                              <div mix={subMetaStyle}>{n.notation_code}</div>
                            </td>
                            <td mix={tableTdStyle}>
                              <div>{n.notation_name}</div>
                              {n.rule_reference ? <div mix={subMetaStyle}>{n.rule_reference}</div> : null}
                            </td>
                            <td mix={tableTdStyle}>
                              {n.is_parameterized ? <span mix={chipStyle}>{n.parameter_count} param(s)</span> : null}{' '}
                              {n.survey_requirement_count > 0 ? <span mix={chipStyle}>{n.survey_requirement_count} survey(s)</span> : null}{' '}
                              {n.ship_type_codes?.length > 0 ? <span mix={chipStyle}>{n.ship_type_codes.join(',')}</span> : null}{' '}
                              {n.required_qualification_code ? <span mix={chipStyle}>Qual: {n.required_qualification_code}</span> : null}
                            </td>
                            <td mix={tableTdStyle}>{n.is_active ? 'Active' : 'Inactive'}</td>
                            <td mix={tableTdStyle}>
                              <div style={{ display: 'flex', gap: '0.4rem', alignItems: 'center' }}>
                                <a
                                  href={`${baseHref}?tab=notations&edit_notation=${n.id}#notation-editor`}
                                  mix={compactActionLinkStyle}
                                >
                                  Edit
                                </a>
                                <form method="post" action={routes.admin.classNotations.notationDelete.href()}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="id" value={String(n.id)} />
                                  <button type="submit" mix={dangerBtnStyle}>Delete</button>
                                </form>
                              </div>
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </section>
            </>
          ) : null}

          {activeTab === 'compatibility' ? (
            <section aria-label="Compatibility rules" mix={panelCardStyle}>
              <h2 mix={sectionTitleStyle}>Compatibility Rules (Requires / Incompatible / Recommended)</h2>
              <form method="post" action={routes.admin.classNotations.compatUpsert.href()} style={{ marginBottom: '1rem' }}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={formGridStyle}>
                  <div mix={fieldStyle}>
                    <label htmlFor="c-not1" mix={labelStyle}>Source Notation *</label>
                    <select id="c-not1" name="notation_id" required mix={inputStyle}>
                      {notations.map((n) => (
                        <option key={n.id} value={String(n.id)}>
                          {n.notation_code} — {n.notation_name}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div mix={fieldStyle}>
                    <label htmlFor="c-type" mix={labelStyle}>Relationship *</label>
                    <select id="c-type" name="compatibility_type" required mix={inputStyle}>
                      <option value="requires">requires</option>
                      <option value="incompatible">incompatible</option>
                      <option value="recommended">recommended</option>
                    </select>
                  </div>
                  <div mix={fieldStyle}>
                    <label htmlFor="c-not2" mix={labelStyle}>Related Notation *</label>
                    <select id="c-not2" name="related_notation_id" required mix={inputStyle}>
                      {notations.map((n) => (
                        <option key={n.id} value={String(n.id)}>
                          {n.notation_code} — {n.notation_name}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div mix={fieldStyle}>
                    <label htmlFor="c-desc" mix={labelStyle}>Description</label>
                    <input id="c-desc" name="description" placeholder="Rule explanation..." mix={inputStyle} />
                  </div>
                  <div>
                    <button type="submit" mix={submitBtnStyle}>Save Rule</button>
                  </div>
                </div>
              </form>

              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Source Notation</th>
                      <th mix={tableThStyle}>Rule</th>
                      <th mix={tableThStyle}>Related Notation</th>
                      <th mix={tableThStyle}>Description</th>
                      <th mix={tableThStyle}>Action</th>
                    </tr>
                  </thead>
                  <tbody>
                    {compatibilities.map((c) => (
                      <tr key={c.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}><span mix={monoTextStyle}>{c.notation_code}</span></td>
                        <td mix={tableTdStyle}><span mix={chipStyle}>{c.compatibility_type}</span></td>
                        <td mix={tableTdBoldStyle}><span mix={monoTextStyle}>{c.related_notation_code}</span></td>
                        <td mix={tableTdStyle}>{c.description ?? '—'}</td>
                        <td mix={tableTdStyle}>
                          <form method="post" action={routes.admin.classNotations.compatDelete.href()}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="id" value={String(c.id)} />
                            <button type="submit" mix={dangerBtnStyle}>Delete</button>
                          </form>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          ) : null}

          {activeTab === 'rendering' ? (
            <section aria-label="Groups and rendering" mix={panelCardStyle}>
              <h2 mix={sectionTitleStyle}>Live Composed String Preview</h2>
              <p mix={monoTextStyle} style={{ padding: '0.75rem 1rem', backgroundColor: 'var(--panel-subtle)', borderRadius: '7px', border: '1px solid var(--line)', fontSize: '1.05rem', marginBottom: '1.25rem' }}>
                {sampleComposed || 'No active notations yet.'}
              </p>

              <h3 mix={sectionTitleStyle}>Configure Group Rendering Override</h3>
              <form method="post" action={routes.admin.classNotations.renderingUpsert.href()} style={{ marginBottom: '1.25rem' }}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={formGridStyle}>
                  <div mix={fieldStyle}>
                    <label htmlFor="r-grp" mix={labelStyle}>Group *</label>
                    <select id="r-grp" name="group_id" required mix={inputStyle}>
                      {groups.map((g) => (
                        <option key={g.id} value={String(g.id)}>{g.group_code} — {g.group_name}</option>
                      ))}
                    </select>
                  </div>
                  <div mix={fieldStyle}>
                    <label htmlFor="r-sep-before" mix={labelStyle}>Separator Before</label>
                    <input id="r-sep-before" name="separator_before" defaultValue=", " mix={inputStyle} />
                  </div>
                  <div mix={fieldStyle}>
                    <label htmlFor="r-sep-within" mix={labelStyle}>Separator Within</label>
                    <input id="r-sep-within" name="separator_within" defaultValue=", " mix={inputStyle} />
                  </div>
                  <div mix={fieldStyle}>
                    <label htmlFor="r-prefix" mix={labelStyle}>Prefix</label>
                    <input id="r-prefix" name="prefix" mix={inputStyle} />
                  </div>
                  <div mix={fieldStyle}>
                    <label htmlFor="r-suffix" mix={labelStyle}>Suffix</label>
                    <input id="r-suffix" name="suffix" mix={inputStyle} />
                  </div>
                  <div mix={fieldStyle}>
                    <label htmlFor="r-order" mix={labelStyle}>Display Order</label>
                    <input id="r-order" name="display_order" type="number" defaultValue="1" mix={inputStyle} />
                  </div>
                  <div>
                    <button type="submit" mix={submitBtnStyle}>Save Rendering</button>
                  </div>
                </div>
              </form>

              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Order</th>
                      <th mix={tableThStyle}>Group</th>
                      <th mix={tableThStyle}>Cardinality (Min / Max)</th>
                      <th mix={tableThStyle}>Default Sep</th>
                      <th mix={tableThStyle}>Rendering Override</th>
                      <th mix={tableThStyle}>Action</th>
                    </tr>
                  </thead>
                  <tbody>
                    {groups.map((g) => {
                      let ov = renderingByGroup.get(g.id)
                      return (
                        <tr key={g.id} mix={tableTrStyle}>
                          <td mix={tableTdStyle}>{ov?.display_order ?? g.display_order}</td>
                          <td mix={tableTdBoldStyle}>
                            {g.group_code} — {g.group_name}
                            <div mix={subMetaStyle}>{g.description ?? ''}</div>
                          </td>
                          <td mix={tableTdStyle}>
                            {g.min_notations} / {g.max_notations ?? '∞'} {g.is_mandatory ? '(Mandatory)' : ''}
                          </td>
                          <td mix={tableTdStyle}>
                            <span mix={monoTextStyle}>
                              before="{g.separator_before ?? ' '}" within="{g.separator_within ?? ','}"
                            </span>
                          </td>
                          <td mix={tableTdStyle}>
                            {ov ? (
                              <span mix={monoTextStyle}>
                                before="{ov.separator_before ?? ''}" within="{ov.separator_within ?? ''}"
                                {ov.prefix ? ` prefix="${ov.prefix}"` : ''}
                                {ov.suffix ? ` suffix="${ov.suffix}"` : ''}
                              </span>
                            ) : (
                              '—'
                            )}
                          </td>
                          <td mix={tableTdStyle}>
                            {ov ? (
                              <form method="post" action={routes.admin.classNotations.renderingDelete.href()}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="id" value={String(ov.id)} />
                                <button type="submit" mix={dangerBtnStyle}>Delete</button>
                              </form>
                            ) : (
                              '—'
                            )}
                          </td>
                        </tr>
                      )
                    })}
                  </tbody>
                </table>
              </div>
            </section>
          ) : null}
        </main>
      </Document>
    )
  }
}
