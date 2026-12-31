import type { Handle } from 'remix/component'
import type { OrganizationRow, OrgUnitRow } from '@mms/pgrst-client'

import { AdminShell } from '../components/admin-shell.tsx'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  compactActionLinkStyle,
  countPillStyle,
  dataTableStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  mutedNoteStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  subMetaStyle,
  successBannerStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import type { PaginationState } from '../../../lib/pagination.ts'
import { PaginationBar } from '../../components/pagination-bar.tsx'
import { ResponsibleOfficeEditor } from '../../public/responsible-office-editor.tsx'

export type OrganizationsProps = {
  role?: string
  organizations: OrganizationRow[]
  pagination?: PaginationState
  officeUnits: OrgUnitRow[]
  csrf: string
  message?: string
  error?: string
}

export function OrganizationsPage(handle: Handle<OrganizationsProps>) {
  return () => {
    let { organizations, pagination, officeUnits, csrf, message, error } = handle.props
    let totalOrgs = pagination?.total ?? organizations.length

    return (
      <AdminShell
        title="Company Responsible Offices | MMS"
        role={handle.props.role ?? 'int_coordinator'}
        activeKey="organizations"
        breadcrumbs={[{ label: 'Companies' }]}
      >

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Company Responsible Offices</h1>
              <p mix={heroSubtitleStyle}>
                Register client and DOC companies and assign each company&apos;s default responsible survey station or regional office.
              </p>
            </div>
            <div mix={actionGroupStyle}>
              <a href={routes.admin.organizations.new.href()} mix={primaryLinkButtonStyle}>
                + Register Company
              </a>
            </div>
          </header>

          {message ? (
            <p role="status" mix={successBannerStyle}>
              {message}
            </p>
          ) : null}
          {error ? (
            <p role="alert" mix={alertBannerStyle}>
              {error}
            </p>
          ) : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Client &amp; DOC Companies <span mix={countPillStyle}>{totalOrgs}</span>
              </h2>
            </div>
            <p mix={mutedNoteStyle}>
              When a company requests a DOC audit or a vessel survey whose port cannot be auto-assigned to a station, the request routes to its responsible office.
            </p>
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th scope="col" mix={tableThStyle}>Organization</th>
                    <th scope="col" mix={tableThStyle}>Type</th>
                    <th scope="col" mix={tableThStyle}>Designated org_admin</th>
                    <th scope="col" mix={tableThStyle}>Users</th>
                    <th scope="col" mix={tableThStyle}>Responsible Office</th>
                    <th scope="col" mix={tableThStyle}>Manage</th>
                  </tr>
                </thead>
                <tbody>
                  {organizations.length === 0 ? (
                    <tr>
                      <td colSpan={6} mix={tableTdStyle}>
                        No active organizations found.
                      </td>
                    </tr>
                  ) : (
                    organizations.map((org) => (
                      <tr key={org.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          <a href={routes.admin.organizations.detail.href({ id: org.id })}>{org.name}</a>
                          {org.imo_company_number ? (
                            <span mix={subMetaStyle}>IMO {org.imo_company_number}</span>
                          ) : null}
                        </td>
                        <td mix={tableTdStyle}>{org.org_type}</td>
                        <td mix={tableTdStyle}>
                          {org.org_admin_name ? (
                            <div>
                              <strong>{org.org_admin_name}</strong>
                              <span mix={subMetaStyle}>{org.org_admin_email ?? ''}</span>
                            </div>
                          ) : (
                            <span mix={badgeToneStyles.warn}>Unassigned</span>
                          )}
                        </td>
                        <td mix={tableTdStyle}>{org.active_member_count ?? 0}</td>
                        <td mix={tableTdStyle}>
                          <ResponsibleOfficeEditor
                            dialogId={`org-office-${org.id}`}
                            action={routes.admin.organizations.setResponsibleOffice.href()}
                            csrf={csrf}
                            currentOfficeId={org.responsible_office_unit_id}
                            currentOfficeName={org.responsible_office_unit_name}
                            emptyLabel="Unassigned"
                            dialogTitle={`Update Responsible Office: ${org.name}`}
                            defaultReason="Updated company responsible office"
                            hiddenFields={{ org_id: org.id }}
                            officeUnits={officeUnits.map((unit) => ({
                              id: unit.id,
                              code: unit.code,
                              name: unit.name,
                              unit_type: unit.unit_type,
                            }))}
                          />
                        </td>
                        <td mix={tableTdStyle}>
                          <a
                            href={routes.admin.organizations.detail.href({ id: org.id })}
                            mix={compactActionLinkStyle}
                          >
                            Users &amp; Contacts
                          </a>
                        </td>
                      </tr>
                    ))
                  )}
                </tbody>
              </table>
            </div>
            {pagination ? (
              <PaginationBar
                pagination={pagination}
                basePath={routes.admin.organizations.index.href()}
                itemLabel="companies"
              />
            ) : null}
          </section>
        </AdminShell>
    )
  }
}
