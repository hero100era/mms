import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { JobRow, JobType, OrganizationRow, OrgUnitRow, ShipRow } from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  breadcrumbNavStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

const formGroupStyle = css({ marginBottom: '1rem' })
const labelStyle = css({ display: 'block', fontWeight: 600, marginBottom: '0.35rem' })
const inputStyle = css({
  width: '100%',
  padding: '0.5rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
})
const gridStyle = css({ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '0.75rem' })
const subPanelStyle = css({
  padding: '1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  marginBottom: '1rem',
})
const actionsRowStyle = css({ display: 'flex', gap: '0.75rem', flexWrap: 'wrap' })

export interface NewJobPageProps {
  csrf: string
  defaultJobType: JobType
  defaultParentJobId?: string
  ships: ShipRow[]
  orgs: OrganizationRow[]
  units: OrgUnitRow[]
  parentJobs: JobRow[]
  error?: string
}

export function NewJobPage(handle: Handle<NewJobPageProps>) {
  return () => {
    let { csrf, defaultJobType, defaultParentJobId, ships, orgs, units, parentJobs, error } = handle.props

    return (
      <Document title="Create Operational Job | MMS">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.jobs.index.href()}>Operational Jobs</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">New Job</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Create Operational Job</h1>
              <p mix={heroSubtitleStyle}>
                Open a direct internal job for Manual Support (MS), PAC, Newbuilding, MC Testing, Survey, or Audit.
              </p>
            </div>
          </header>

          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          <section mix={panelCardStyle}>
            <form method="post" action={routes.jobs.create.href()}>
              <input type="hidden" name="_csrf" value={csrf} />

              <div mix={gridStyle}>
                <div mix={formGroupStyle}>
                  <label htmlFor="job-type" mix={labelStyle}>Job Stream *</label>
                  <select id="job-type" name="job_type" required mix={inputStyle}>
                    <option value="survey" selected={defaultJobType === 'survey'}>Survey (In-Service)</option>
                    <option value="audit" selected={defaultJobType === 'audit'}>Audit (SMC / ISPS / MLC / DOC)</option>
                    <option value="mc_testing" selected={defaultJobType === 'mc_testing'}>MC Testing (Materials &amp; Components)</option>
                    <option value="newbuilding" selected={defaultJobType === 'newbuilding'}>Newbuilding Construction</option>
                    <option value="pac" selected={defaultJobType === 'pac'}>Plan Approval Centre (PAC)</option>
                    <option value="manual_support" selected={defaultJobType === 'manual_support'}>Manual Support (MS)</option>
                  </select>
                </div>

                <div mix={formGroupStyle}>
                  <label htmlFor="job-office" mix={labelStyle}>Office Unit *</label>
                  <select id="job-office" name="office_unit_id" required mix={inputStyle}>
                    {units.map((u) => (
                      <option key={u.id} value={u.id}>
                        {u.name} ({u.code})
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <div mix={gridStyle}>
                <div mix={formGroupStyle}>
                  <label htmlFor="job-ship" mix={labelStyle}>Target Vessel (optional for DOC / MC Testing)</label>
                  <select id="job-ship" name="ship_id" mix={inputStyle}>
                    <option value="">— None —</option>
                    {ships.map((s) => (
                      <option key={s.id} value={s.id}>
                        {s.name} (IMO {s.imo_number})
                      </option>
                    ))}
                  </select>
                </div>

                <div mix={formGroupStyle}>
                  <label htmlFor="job-org" mix={labelStyle}>Target Organization / Manufacturer</label>
                  <select id="job-org" name="org_id" mix={inputStyle}>
                    <option value="">— None —</option>
                    {orgs.map((o) => (
                      <option key={o.id} value={o.id}>
                        {o.name}
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <div mix={gridStyle}>
                <div mix={formGroupStyle}>
                  <label htmlFor="job-parent" mix={labelStyle}>Parent Project Job (Newbuilding stages)</label>
                  <select id="job-parent" name="parent_job_id" mix={inputStyle}>
                    <option value="">— Standalone Job —</option>
                    {parentJobs.map((pj) => (
                      <option key={pj.id} value={pj.id} selected={defaultParentJobId === pj.id}>
                        {pj.job_type.toUpperCase()} — {pj.description || pj.id.slice(0, 8)}
                      </option>
                    ))}
                  </select>
                </div>

                <div mix={formGroupStyle}>
                  <label htmlFor="job-location" mix={labelStyle}>Location / Port / Works</label>
                  <input id="job-location" name="location" type="text" placeholder="e.g., Shanghai Shipyard" mix={inputStyle} />
                </div>
              </div>

              <div mix={formGroupStyle}>
                <label htmlFor="job-description" mix={labelStyle}>Description *</label>
                <input
                  id="job-description"
                  name="description"
                  type="text"
                  required
                  placeholder="Concise operational job description"
                  mix={inputStyle}
                />
              </div>

              <div mix={subPanelStyle}>
                <h3>Manual-Support Staged Mutation (used when Job Stream = Manual Support)</h3>
                <div mix={gridStyle}>
                  <div mix={formGroupStyle}>
                    <label htmlFor="ms-action" mix={labelStyle}>Action Kind</label>
                    <select id="ms-action" name="ms_action_kind" mix={inputStyle}>
                      <option value="">— Not Manual Support —</option>
                      <option value="ship_status_change">Change Vessel Status (fleet.ship.status)</option>
                      <option value="finding_issue">Issue Finding / Condition</option>
                      <option value="finding_update">Update Finding / Condition</option>
                      <option value="finding_close">Close Finding / Condition</option>
                      <option value="finding_delete">Void / Delete Finding</option>
                    </select>
                  </div>
                  <div mix={formGroupStyle}>
                    <label htmlFor="ms-new-status" mix={labelStyle}>New Vessel Status (for ship_status_change)</label>
                    <select id="ms-new-status" name="ms_new_status" mix={inputStyle}>
                      <option value="">— Select —</option>
                      <option value="in_service">in_service</option>
                      <option value="laid_up">laid_up</option>
                      <option value="suspended">suspended</option>
                      <option value="withdrawn">withdrawn</option>
                      <option value="scrapped">scrapped</option>
                    </select>
                  </div>
                </div>
                <div mix={gridStyle}>
                  <div mix={formGroupStyle}>
                    <label htmlFor="ms-finding-id" mix={labelStyle}>Target Finding UUID (for update/close/delete)</label>
                    <input id="ms-finding-id" name="ms_finding_id" type="text" placeholder="Optional UUID" mix={inputStyle} />
                  </div>
                  <div mix={formGroupStyle}>
                    <label htmlFor="ms-subject" mix={labelStyle}>Finding Subject (for issue/update)</label>
                    <input id="ms-subject" name="ms_subject" type="text" placeholder="Optional subject" mix={inputStyle} />
                  </div>
                </div>
              </div>

              <div mix={formGroupStyle}>
                <label htmlFor="job-reason" mix={labelStyle}>Creation Reason *</label>
                <input
                  id="job-reason"
                  name="reason"
                  type="text"
                  required
                  defaultValue="Operational job opened"
                  mix={inputStyle}
                />
              </div>

              <div mix={actionsRowStyle}>
                <button type="submit" mix={primaryLinkButtonStyle}>Create Job</button>
                <a href={routes.jobs.index.href()} mix={secondaryLinkButtonStyle}>Cancel</a>
              </div>
            </form>
          </section>
        </main>
      </Document>
    )
  }
}
