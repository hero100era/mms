import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  QualMatrixColumn,
  QualMatrixRow,
  QualMatrixRowModuleMapRow,
  QualTrainingModuleDependencyRow,
  QualTrainingModuleRow,
  TrainingCourseRow,
  TrainingPathPreviewResult,
} from '@mms/pgrst-client'

import { Document } from '../../../document.tsx'
import { TrainingWorkflowNav } from '../../../../components/training-workflow-nav.tsx'
import { routes } from '../../../../routes.ts'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  countPillStyle,
  dataTableStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  mutedNoteStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../theme.ts'

export type CatalogTab = 'courses' | 'modules' | 'dependencies'

const tabBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.5rem',
  marginBottom: '1rem',
  borderBottom: '1px solid var(--line)',
  paddingBottom: '0.6rem',
})

const tabLinkStyle = css({
  padding: '0.45rem 0.9rem',
  borderRadius: '6px',
  fontSize: '0.86rem',
  fontWeight: 600,
  textDecoration: 'none',
  color: 'var(--ink)',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const tabLinkActiveStyle = css({
  backgroundColor: 'var(--accent)',
  color: '#fff',
  borderColor: 'var(--accent)',
})

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(13.5rem, 1fr))',
  gap: '0.85rem',
  marginBottom: '1rem',
})

const labelStyle = css({
  display: 'block',
  fontSize: '0.82rem',
  fontWeight: 600,
  marginBottom: '0.25rem',
})

const inputStyle = css({
  width: '100%',
  padding: '0.45rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
})

const checkboxGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fill, minmax(16rem, 1fr))',
  gap: '0.35rem 0.75rem',
  padding: '0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  maxHeight: '12rem',
  overflowY: 'auto',
})

const checkboxLabelStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  fontSize: '0.8rem',
  cursor: 'pointer',
})

const dangerBtnStyle = css({
  padding: '0.28rem 0.6rem',
  borderRadius: '6px',
  fontSize: '0.78rem',
  fontWeight: 600,
  cursor: 'pointer',
  border: '1px solid var(--danger-line)',
  backgroundColor: 'var(--danger-bg)',
  color: 'var(--danger-ink)',
})

const editLinkStyle = css({
  padding: '0.28rem 0.6rem',
  borderRadius: '6px',
  fontSize: '0.78rem',
  fontWeight: 600,
  textDecoration: 'none',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
})

const rowActionsStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.4rem',
  alignItems: 'center',
})

const previewBoxStyle = css({
  marginTop: '1rem',
  padding: '0.9rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const fieldBlockStyle = css({
  marginBottom: '0.9rem',
})

const editingBannerStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  padding: '0.65rem 0.9rem',
  marginBottom: '0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--panel-subtle)',
  fontSize: '0.88rem',
})

const inlineFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.5rem',
  alignItems: 'flex-end',
})

export interface TrainingCatalogPageProps {
  csrf: string
  role: string
  activeTab: CatalogTab
  courses: TrainingCourseRow[]
  modules: QualTrainingModuleRow[]
  dependencies: QualTrainingModuleDependencyRow[]
  rowModuleMaps: QualMatrixRowModuleMapRow[]
  matrixRows: QualMatrixRow[]
  matrixColumns: QualMatrixColumn[]
  editCourseCode?: string
  editModuleCode?: string
  previewRow?: string
  previewCol?: string
  pathPreview?: TrainingPathPreviewResult
  message?: string
  error?: string
}

export function TrainingCatalogPage(handle: Handle<TrainingCatalogPageProps>) {
  return () => {
    let {
      csrf,
      role,
      activeTab,
      courses,
      modules,
      dependencies,
      rowModuleMaps,
      matrixRows,
      matrixColumns,
      editCourseCode,
      editModuleCode,
      previewRow,
      previewCol,
      pathPreview,
      message,
      error,
    } = handle.props

    let uniqueColumns = Array.from(
      new Map(matrixColumns.map((c) => [c.code, `${c.code} — ${c.label}`])).entries(),
    ).sort((a, b) => a[0].localeCompare(b[0]))

    let tModules = modules.filter((m) => m.module_type === 'T')
    let editingCourse = editCourseCode ? courses.find((c) => c.code === editCourseCode) : undefined
    let editingCourseModules = new Set(editingCourse?.module_codes ?? [])
    let editingModule = editModuleCode ? modules.find((m) => m.code === editModuleCode) : undefined

    return (
      <Document title="RO Code Appendix 2 Curriculum & Mandatory Courses">
        <div mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a> /{' '}
            <a href={routes.training.index.href()}>Training &amp; Qualifications</a> /{' '}
            <span>RO Code Curriculum</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <h1 mix={heroTitleStyle}>RO Code Appendix 2 Curriculum &amp; Mandatory Courses</h1>
            <p mix={heroSubtitleStyle}>
              Maintain mandatory courses and their passing exam scores, link each course to RO Code Appendix 2 theoretical
              modules for auto-enrollment, and govern matrix mappings and prerequisites.
            </p>
          </header>

          <TrainingWorkflowNav active="catalog" role={role} />

          {message ? <div mix={successBannerStyle}>{message}</div> : null}
          {error ? <div mix={alertBannerStyle}>{error}</div> : null}

          <nav aria-label="Curriculum Tabs" mix={tabBarStyle}>
            <a
              href={`${routes.admin.trainingCatalog.index.href()}?tab=courses`}
              mix={activeTab === 'courses' ? [tabLinkStyle, tabLinkActiveStyle] : tabLinkStyle}
            >
              1. Mandatory Courses ({courses.length})
            </a>
            <a
              href={`${routes.admin.trainingCatalog.index.href()}?tab=modules`}
              mix={activeTab === 'modules' ? [tabLinkStyle, tabLinkActiveStyle] : tabLinkStyle}
            >
              2. RO Code Appendix 2 Modules &amp; Matrix Mappings ({modules.length})
            </a>
            <a
              href={`${routes.admin.trainingCatalog.index.href()}?tab=dependencies`}
              mix={activeTab === 'dependencies' ? [tabLinkStyle, tabLinkActiveStyle] : tabLinkStyle}
            >
              3. Prerequisite DAG &amp; Path Preview ({dependencies.length})
            </a>
          </nav>

          {activeTab === 'courses' ? (
            <section id="course-editor" mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>
                  {editingCourse ? `Edit Mandatory Course: ${editingCourse.code}` : 'Add Mandatory / Refresher Course'}
                </h2>
                <span mix={countPillStyle}>{courses.length} courses</span>
              </div>
              {editingCourse ? (
                <div role="status" mix={editingBannerStyle}>
                  <span>
                    Editing <code>{editingCourse.code}</code> — {editingCourse.title}. Update fields below and click{' '}
                    <strong>Update Mandatory Course</strong>.
                  </span>
                  <a href={`${routes.admin.trainingCatalog.index.href()}?tab=courses`} mix={secondaryLinkButtonStyle}>
                    Cancel Edit
                  </a>
                </div>
              ) : null}
              <p mix={mutedNoteStyle}>
                Course examinations govern theoretical module completion: when a surveyor passes and verifies all courses linked
                to an RO Code Appendix 2 theoretical module, that module is automatically marked passed.
              </p>

              <form method="post" action={routes.admin.trainingCatalog.courseUpsert.href()} mix={fieldBlockStyle}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="sync_modules" value="1" />
                <div mix={formGridStyle}>
                  <div>
                    <label for="course-code" mix={labelStyle}>Course Code</label>
                    <input
                      id="course-code"
                      name="code"
                      type="text"
                      required
                      readOnly={Boolean(editingCourse)}
                      defaultValue={editingCourse?.code ?? ''}
                      placeholder="e.g. RO-T-HULL-101"
                      mix={inputStyle}
                    />
                  </div>
                  <div>
                    <label for="course-title" mix={labelStyle}>Course Title</label>
                    <input
                      id="course-title"
                      name="title"
                      type="text"
                      required
                      defaultValue={editingCourse?.title ?? ''}
                      placeholder="Hull Structure & Classification Rules"
                      mix={inputStyle}
                    />
                  </div>
                  <div>
                    <label for="course-kind" mix={labelStyle}>Training Kind</label>
                    <select id="course-kind" name="training_kind" mix={inputStyle}>
                      <option value="theoretical" selected={editingCourse?.training_kind === 'theoretical'}>
                        Theoretical (RO Code T-Module)
                      </option>
                      <option value="refresher" selected={editingCourse?.training_kind === 'refresher'}>
                        Refresher
                      </option>
                      <option value="flag_briefing" selected={editingCourse?.training_kind === 'flag_briefing'}>
                        Flag State Briefing
                      </option>
                      <option value="regulatory_update" selected={editingCourse?.training_kind === 'regulatory_update'}>
                        Regulatory Update
                      </option>
                    </select>
                  </div>
                  <div>
                    <label for="course-delivery" mix={labelStyle}>Delivery Mode</label>
                    <select id="course-delivery" name="delivery_mode" mix={inputStyle}>
                      <option value="classroom" selected={editingCourse?.delivery_mode === 'classroom'}>Classroom</option>
                      <option value="elearning" selected={editingCourse?.delivery_mode === 'elearning'}>E-Learning</option>
                      <option value="blended" selected={editingCourse?.delivery_mode === 'blended'}>Blended</option>
                      <option value="external" selected={editingCourse?.delivery_mode === 'external'}>External Provider</option>
                    </select>
                  </div>
                  <div>
                    <label for="course-hours" mix={labelStyle}>Duration (Hours)</label>
                    <input
                      id="course-hours"
                      name="duration_hours"
                      type="number"
                      step="0.5"
                      min="0"
                      defaultValue={editingCourse ? String(editingCourse.duration_hours) : '16'}
                      mix={inputStyle}
                    />
                  </div>
                  <div>
                    <label for="course-score" mix={labelStyle}>Passing Exam Score (%)</label>
                    <input
                      id="course-score"
                      name="passing_score"
                      type="number"
                      step="1"
                      min="0"
                      max="100"
                      defaultValue={editingCourse ? (editingCourse.passing_score != null ? String(editingCourse.passing_score) : '') : '80'}
                      mix={inputStyle}
                    />
                  </div>
                  <div>
                    <label for="course-validity" mix={labelStyle}>Validity (Months, blank = permanent)</label>
                    <input
                      id="course-validity"
                      name="validity_months"
                      type="number"
                      min="1"
                      defaultValue={editingCourse?.validity_months != null ? String(editingCourse.validity_months) : ''}
                      placeholder="36"
                      mix={inputStyle}
                    />
                  </div>
                  <div>
                    <label for="course-desc" mix={labelStyle}>Description / Syllabus Ref</label>
                    <input
                      id="course-desc"
                      name="description"
                      type="text"
                      defaultValue={editingCourse?.description ?? ''}
                      placeholder="RO Code Part 2 Appendix 2 syllabus..."
                      mix={inputStyle}
                    />
                  </div>
                  {editingCourse ? (
                    <div>
                      <label for="course-active" mix={labelStyle}>Status</label>
                      <select id="course-active" name="active" mix={inputStyle}>
                        <option value="true" selected={editingCourse.active}>Active (Auto-enroll enabled)</option>
                        <option value="false" selected={!editingCourse.active}>Inactive (Retired)</option>
                      </select>
                    </div>
                  ) : null}
                </div>

                <div mix={fieldBlockStyle}>
                  <span mix={labelStyle}>
                    Linked RO Code Appendix 2 Theoretical (T) Modules (auto-enrolls this course when a training plan includes these modules)
                  </span>
                  <div mix={checkboxGridStyle}>
                    {tModules.map((m) => (
                      <label key={m.code} mix={checkboxLabelStyle}>
                        <input
                          type="checkbox"
                          name="module_codes"
                          value={m.code}
                          defaultChecked={editingCourseModules.has(m.code)}
                        />
                        <span><code>{m.code}</code> — {m.title}</span>
                      </label>
                    ))}
                  </div>
                </div>

                <div mix={actionGroupStyle}>
                  <button type="submit" mix={primaryLinkButtonStyle}>
                    {editingCourse ? 'Update Mandatory Course' : 'Add Mandatory Course'}
                  </button>
                  {editingCourse ? (
                    <a href={`${routes.admin.trainingCatalog.index.href()}?tab=courses`} mix={secondaryLinkButtonStyle}>
                      Cancel Edit
                    </a>
                  ) : null}
                </div>
              </form>

              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Code &amp; Title</th>
                      <th mix={tableThStyle}>Kind / Mode</th>
                      <th mix={tableThStyle}>Hours &amp; Exam Pass %</th>
                      <th mix={tableThStyle}>Validity</th>
                      <th mix={tableThStyle}>Linked RO Code Modules</th>
                      <th mix={tableThStyle}>Status</th>
                      <th mix={tableThStyle}>Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {courses.map((c) => (
                      <tr key={c.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          <div><code>{c.code}</code> — {c.title}</div>
                          {c.description ? <div mix={mutedNoteStyle}>{c.description}</div> : null}
                        </td>
                        <td mix={tableTdStyle}>{c.training_kind} · {c.delivery_mode}</td>
                        <td mix={tableTdStyle}>
                          {c.duration_hours}h · {c.passing_score != null ? `Pass >= ${c.passing_score}%` : 'No exam'}
                        </td>
                        <td mix={tableTdStyle}>{c.validity_months != null ? `${c.validity_months}m` : 'Permanent'}</td>
                        <td mix={tableTdStyle}>
                          {c.module_codes && c.module_codes.length > 0 ? c.module_codes.join(', ') : '—'}
                        </td>
                        <td mix={tableTdStyle}>
                          <span mix={c.active ? badgeToneStyles.success : badgeToneStyles.neutral}>
                            {c.active ? 'Active' : 'Inactive'}
                          </span>
                        </td>
                        <td mix={tableTdStyle}>
                          <div mix={rowActionsStyle}>
                            {editingCourse?.code === c.code ? (
                              <span mix={badgeToneStyles.info}>Editing</span>
                            ) : (
                              <a
                                href={`${routes.admin.trainingCatalog.index.href()}?tab=courses&edit_course=${encodeURIComponent(c.code)}#course-editor`}
                                mix={editLinkStyle}
                              >
                                Edit
                              </a>
                            )}
                            <form method="post" action={routes.admin.trainingCatalog.courseDelete.href()}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="code" value={c.code} />
                              <button type="submit" mix={dangerBtnStyle}>Delete</button>
                            </form>
                          </div>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          ) : null}

          {activeTab === 'modules' ? (
            <>
              <section id="module-editor" mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 mix={sectionTitleStyle}>
                    {editingModule ? `Edit RO Code Module: ${editingModule.code}` : 'RO Code Appendix 2 Modules (T / P)'}
                  </h2>
                  <span mix={countPillStyle}>{modules.length} modules</span>
                </div>
                {editingModule ? (
                  <div role="status" mix={editingBannerStyle}>
                    <span>
                      Editing <code>{editingModule.code}</code> — {editingModule.title}. Update fields below and click{' '}
                      <strong>Update RO Code Module</strong>.
                    </span>
                    <a href={`${routes.admin.trainingCatalog.index.href()}?tab=modules`} mix={secondaryLinkButtonStyle}>
                      Cancel Edit
                    </a>
                  </div>
                ) : null}
                <p mix={mutedNoteStyle}>
                  Link mandatory courses and their exam passing scores in Tab 1 (Mandatory Courses). Map modules to Qualification
                  Matrix cells in the table below.
                </p>

                <form method="post" action={routes.admin.trainingCatalog.moduleUpsert.href()} mix={fieldBlockStyle}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={formGridStyle}>
                    <div>
                      <label for="mod-code" mix={labelStyle}>Module Code</label>
                      <input
                        id="mod-code"
                        name="code"
                        type="text"
                        required
                        readOnly={Boolean(editingModule)}
                        defaultValue={editingModule?.code ?? ''}
                        placeholder="e.g. TM-HULL-1 or PM-SOLAS-SE"
                        mix={inputStyle}
                      />
                    </div>
                    <div>
                      <label for="mod-type" mix={labelStyle}>Module Type</label>
                      <select id="mod-type" name="module_type" mix={inputStyle}>
                        <option value="T" selected={editingModule?.module_type === 'T'}>
                          T — Theoretical (Completed via linked course exams)
                        </option>
                        <option value="P" selected={editingModule?.module_type === 'P'}>
                          P — Practical (Confirmed by Tutor)
                        </option>
                      </select>
                    </div>
                    <div>
                      <label for="mod-title" mix={labelStyle}>Title</label>
                      <input
                        id="mod-title"
                        name="title"
                        type="text"
                        required
                        defaultValue={editingModule?.title ?? ''}
                        placeholder="SOLAS Safety Equipment Theoretical"
                        mix={inputStyle}
                      />
                    </div>
                    <div>
                      <label for="mod-ref" mix={labelStyle}>RO Code Appendix 2 Reference</label>
                      <input
                        id="mod-ref"
                        name="ro_code_ref"
                        type="text"
                        defaultValue={editingModule?.ro_code_ref ?? ''}
                        placeholder="RO Code App.2 §2.1 / IACS PR 7"
                        mix={inputStyle}
                      />
                    </div>
                    <div>
                      <label for="mod-practical" mix={labelStyle}>Min Practical Count (P-modules only)</label>
                      <input
                        id="mod-practical"
                        name="min_practical_count"
                        type="number"
                        min="0"
                        defaultValue={editingModule ? String(editingModule.min_practical_count) : '1'}
                        mix={inputStyle}
                      />
                    </div>
                    <div>
                      <label for="mod-general" mix={labelStyle}>General Onboarding Module?</label>
                      <select id="mod-general" name="is_general" mix={inputStyle}>
                        <option value="false" selected={!editingModule?.is_general}>
                          No — Specific to mapped matrix rows
                        </option>
                        <option value="true" selected={Boolean(editingModule?.is_general)}>
                          Yes — Auto-enrolled on all onboarding plans
                        </option>
                      </select>
                    </div>
                    <div>
                      <label for="mod-eval" mix={labelStyle}>Evaluation Criteria (PR 7)</label>
                      <input
                        id="mod-eval"
                        name="evaluation_criteria"
                        type="text"
                        defaultValue={editingModule?.evaluation_criteria ?? ''}
                        placeholder="Pass linked course exam(s) or tutor sign-off"
                        mix={inputStyle}
                      />
                    </div>
                  </div>

                  <div mix={actionGroupStyle}>
                    <button type="submit" mix={primaryLinkButtonStyle}>
                      {editingModule ? 'Update RO Code Module' : 'Save RO Code Module'}
                    </button>
                    {editingModule ? (
                      <a href={`${routes.admin.trainingCatalog.index.href()}?tab=modules`} mix={secondaryLinkButtonStyle}>
                        Cancel Edit
                      </a>
                    ) : null}
                  </div>
                </form>

                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Code</th>
                        <th mix={tableThStyle}>Type</th>
                        <th mix={tableThStyle}>Title &amp; RO Ref</th>
                        <th mix={tableThStyle}>Completion Rule</th>
                        <th mix={tableThStyle}>Linked Courses (Tab 1)</th>
                        <th mix={tableThStyle}>Prerequisites</th>
                        <th mix={tableThStyle}>Action</th>
                      </tr>
                    </thead>
                    <tbody>
                      {modules.map((m) => (
                        <tr key={m.code} mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>
                            <code>{m.code}</code>
                            {m.is_general ? ' (General)' : ''}
                          </td>
                          <td mix={tableTdStyle}>
                            <span mix={m.module_type === 'T' ? badgeToneStyles.info : badgeToneStyles.warn}>
                              {m.module_type}
                            </span>
                          </td>
                          <td mix={tableTdStyle}>
                            <div>{m.title}</div>
                            {m.ro_code_ref ? <div mix={mutedNoteStyle}>{m.ro_code_ref}</div> : null}
                          </td>
                          <td mix={tableTdStyle}>
                            {m.module_type === 'T' ? 'Pass linked course exam(s)' : `${m.min_practical_count} practical(s) + Tutor`}
                          </td>
                          <td mix={tableTdStyle}>
                            {m.course_codes.length > 0 ? m.course_codes.join(', ') : '—'}
                          </td>
                          <td mix={tableTdStyle}>
                            {m.prerequisite_codes && m.prerequisite_codes.length > 0 ? m.prerequisite_codes.join(', ') : '—'}
                          </td>
                          <td mix={tableTdStyle}>
                            {editingModule?.code === m.code ? (
                              <span mix={badgeToneStyles.info}>Editing</span>
                            ) : (
                              <a
                                href={`${routes.admin.trainingCatalog.index.href()}?tab=modules&edit_module=${encodeURIComponent(m.code)}#module-editor`}
                                mix={editLinkStyle}
                              >
                                Edit
                              </a>
                            )}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </section>

              <section mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 mix={sectionTitleStyle}>Column-Aware Matrix Row &rarr; Module Mappings</h2>
                  <span mix={countPillStyle}>{rowModuleMaps.length} mappings</span>
                </div>
                <p mix={mutedNoteStyle}>
                  Use `*` for all survey columns on a row, or target a specific survey column.
                </p>

                <form method="post" action={routes.admin.trainingCatalog.mapUpsert.href()} mix={fieldBlockStyle}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={inlineFormStyle}>
                    <div>
                      <label for="map-row" mix={labelStyle}>Matrix Row</label>
                      <select id="map-row" name="row_code" required mix={inputStyle}>
                        {matrixRows.map((r) => (
                          <option key={r.code} value={r.code}>{r.code} — {r.label}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label for="map-col" mix={labelStyle}>Column (`*` = All)</label>
                      <select id="map-col" name="col_code" mix={inputStyle}>
                        <option value="*">* (All columns)</option>
                        {uniqueColumns.map(([code, label]) => (
                          <option key={code} value={code}>{label}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label for="map-mod" mix={labelStyle}>RO Code Module</label>
                      <select id="map-mod" name="module_code" required mix={inputStyle}>
                        {modules.map((m) => (
                          <option key={m.code} value={m.code}>{m.code} ({m.module_type}) — {m.title}</option>
                        ))}
                      </select>
                    </div>
                    <button type="submit" mix={primaryLinkButtonStyle}>Add Mapping</button>
                  </div>
                </form>

                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Matrix Row</th>
                        <th mix={tableThStyle}>Column</th>
                        <th mix={tableThStyle}>Module</th>
                        <th mix={tableThStyle}>Action</th>
                      </tr>
                    </thead>
                    <tbody>
                      {rowModuleMaps.map((rm) => (
                        <tr key={`${rm.row_code}-${rm.col_code}-${rm.module_code}`} mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>{rm.row_code} — {rm.row_label}</td>
                          <td mix={tableTdStyle}>{rm.col_code}</td>
                          <td mix={tableTdStyle}>{rm.module_code} ({rm.module_type}) — {rm.module_title}</td>
                          <td mix={tableTdStyle}>
                            <form method="post" action={routes.admin.trainingCatalog.mapDelete.href()}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="row_code" value={rm.row_code} />
                              <input type="hidden" name="col_code" value={rm.col_code} />
                              <input type="hidden" name="module_code" value={rm.module_code} />
                              <button type="submit" mix={dangerBtnStyle}>Remove</button>
                            </form>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </section>
            </>
          ) : null}

          {activeTab === 'dependencies' ? (
            <>
              <section mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 mix={sectionTitleStyle}>Module Prerequisite DAG (Cycle-Protected)</h2>
                  <span mix={countPillStyle}>{dependencies.length} edges</span>
                </div>
                <p mix={mutedNoteStyle}>
                  Define strict prerequisites (e.g., Practical `P` module requires Theoretical `T` module, or `TM-CLS-HULL` requires `TM-GEN-RO`). Circular chains are automatically rejected by the database.
                </p>

                <form method="post" action={routes.admin.trainingCatalog.depUpsert.href()} mix={fieldBlockStyle}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={inlineFormStyle}>
                    <div>
                      <label for="dep-mod" mix={labelStyle}>Target Module</label>
                      <select id="dep-mod" name="module_code" required mix={inputStyle}>
                        {modules.map((m) => (
                          <option key={m.code} value={m.code}>{m.code} ({m.module_type}) — {m.title}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label for="dep-prereq" mix={labelStyle}>Requires Prerequisite Module</label>
                      <select id="dep-prereq" name="prerequisite_module_code" required mix={inputStyle}>
                        {modules.map((m) => (
                          <option key={m.code} value={m.code}>{m.code} ({m.module_type}) — {m.title}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label for="dep-kind" mix={labelStyle}>Enforcement</label>
                      <select id="dep-kind" name="dependency_kind" mix={inputStyle}>
                        <option value="strict">Strict (Blocks progression)</option>
                        <option value="recommended">Recommended</option>
                      </select>
                    </div>
                    <button type="submit" mix={primaryLinkButtonStyle}>Add Prerequisite</button>
                  </div>
                </form>

                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Module</th>
                        <th mix={tableThStyle}>Requires Prerequisite</th>
                        <th mix={tableThStyle}>Kind</th>
                        <th mix={tableThStyle}>Action</th>
                      </tr>
                    </thead>
                    <tbody>
                      {dependencies.map((d) => (
                        <tr key={`${d.module_code}-${d.prerequisite_module_code}`} mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>{d.module_code} ({d.module_type}) — {d.module_title}</td>
                          <td mix={tableTdStyle}>{d.prerequisite_module_code} ({d.prerequisite_type}) — {d.prerequisite_title}</td>
                          <td mix={tableTdStyle}>
                            <span mix={d.dependency_kind === 'strict' ? badgeToneStyles.danger : badgeToneStyles.neutral}>
                              {d.dependency_kind}
                            </span>
                          </td>
                          <td mix={tableTdStyle}>
                            <form method="post" action={routes.admin.trainingCatalog.depDelete.href()}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="module_code" value={d.module_code} />
                              <input type="hidden" name="prerequisite_module_code" value={d.prerequisite_module_code} />
                              <button type="submit" mix={dangerBtnStyle}>Remove</button>
                            </form>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </section>

              <section mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 mix={sectionTitleStyle}>Live Training Path Preview (Transitive Expansion)</h2>
                </div>
                <p mix={mutedNoteStyle}>
                  Simulate which RO Code Appendix 2 modules and linked mandatory courses will be auto-enrolled when a training plan targets a specific qualification matrix cell.
                </p>

                <form method="get" action={routes.admin.trainingCatalog.index.href()} mix={inlineFormStyle}>
                  <input type="hidden" name="tab" value="dependencies" />
                  <div>
                    <label for="prev-row" mix={labelStyle}>Matrix Row</label>
                    <select id="prev-row" name="preview_row" mix={inputStyle}>
                      {matrixRows.map((r) => (
                        <option key={r.code} value={r.code} selected={r.code === previewRow}>
                          {r.code} — {r.label}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label for="prev-col" mix={labelStyle}>Column</label>
                    <select id="prev-col" name="preview_col" mix={inputStyle}>
                      <option value="*" selected={!previewCol || previewCol === '*'}>* (All)</option>
                      {uniqueColumns.map(([code, label]) => (
                        <option key={code} value={code} selected={code === previewCol}>{label}</option>
                      ))}
                    </select>
                  </div>
                  <button type="submit" mix={secondaryLinkButtonStyle}>Preview Resolved Path</button>
                </form>

                {pathPreview ? (
                  <div mix={previewBoxStyle}>
                    <h3>
                      Resolved Path for {pathPreview.row_code} [{pathPreview.col_code}] — {pathPreview.modules.length} module(s), {pathPreview.courses.length} course(s)
                    </h3>
                    <div mix={tableRegionStyle}>
                      <table mix={dataTableStyle}>
                        <thead mix={tableHeadStyle}>
                          <tr>
                            <th mix={tableThStyle}>Module</th>
                            <th mix={tableThStyle}>Type</th>
                            <th mix={tableThStyle}>Title</th>
                            <th mix={tableThStyle}>Depth</th>
                            <th mix={tableThStyle}>Prerequisites</th>
                          </tr>
                        </thead>
                        <tbody>
                          {pathPreview.modules.map((pm) => (
                            <tr key={pm.code} mix={tableTrStyle}>
                              <td mix={tableTdBoldStyle}>{pm.code}</td>
                              <td mix={tableTdStyle}>{pm.module_type}</td>
                              <td mix={tableTdStyle}>{pm.title}</td>
                              <td mix={tableTdStyle}>{pm.depth}</td>
                              <td mix={tableTdStyle}>{pm.prerequisites.length > 0 ? pm.prerequisites.join(', ') : '—'}</td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                    {pathPreview.courses.length > 0 ? (
                      <p mix={mutedNoteStyle}>
                        Auto-enrolled mandatory courses: {pathPreview.courses.map((c) => `${c.course_code} (${c.course_title})`).join(', ')}
                      </p>
                    ) : null}
                  </div>
                ) : null}
              </section>
            </>
          ) : null}
        </div>
      </Document>
    )
  }
}
