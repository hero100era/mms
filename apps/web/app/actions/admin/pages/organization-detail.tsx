import type { Handle } from 'remix/component'
import type {
  FlagRow,
  OrganizationAddressRow,
  OrganizationRow,
  OrgMemberRow,
  OrgUnitRow,
} from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  pageShellStyle,
  panelCardStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import { ResponsibleOfficeEditor } from '../../public/responsible-office-editor.tsx'
import { CompanyWorkspaceSections } from '../../public/company-workspace.tsx'

export type OrganizationDetailProps = {
  csrf: string
  organization: OrganizationRow
  officeUnits: OrgUnitRow[]
  addresses: OrganizationAddressRow[]
  members: OrgMemberRow[]
  flags: FlagRow[]
  canManageMembers: boolean
  canEditCompany: boolean
  message?: string
  error?: string
}

export function OrganizationDetailPage(handle: Handle<OrganizationDetailProps>) {
  return () => {
    let {
      csrf,
      organization,
      officeUnits,
      addresses,
      members,
      flags,
      canManageMembers,
      canEditCompany,
      message,
      error,
    } = handle.props

    return (
      <Document title={`${organization.name} | Company Directory | MMS`}>
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.admin.organizations.index.href()}>Companies &amp; Responsible Offices</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">{organization.name}</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>{organization.name}</h1>
              <p mix={heroSubtitleStyle}>
                Company profile, addresses, responsible office, designated{' '}
                <code>org_admin</code>, and external maritime contacts.
              </p>
            </div>
            <a href={routes.admin.organizations.index.href()} mix={secondaryLinkButtonStyle}>
              Back to Companies
            </a>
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
              <h2 mix={sectionTitleStyle}>Responsible Survey Office</h2>
              <span mix={badgeToneStyles.neutral}>{organization.org_type}</span>
            </div>
            <ResponsibleOfficeEditor
              dialogId={`org-detail-office-${organization.id}`}
              action={routes.admin.organizations.setResponsibleOffice.href()}
              csrf={csrf}
              currentOfficeId={organization.responsible_office_unit_id}
              currentOfficeName={organization.responsible_office_unit_name}
              emptyLabel="Unassigned"
              dialogTitle={`Update Responsible Office: ${organization.name}`}
              defaultReason="Updated company responsible office"
              hiddenFields={{ org_id: organization.id }}
              officeUnits={officeUnits.map((unit) => ({
                id: unit.id,
                code: unit.code,
                name: unit.name,
                unit_type: unit.unit_type,
              }))}
            />
          </section>

          <CompanyWorkspaceSections
            csrf={csrf}
            organization={organization}
            addresses={addresses}
            members={members}
            flags={flags}
            mode="admin"
            canManageProfile={canEditCompany}
            canManageMembers={canManageMembers}
            canEditMasterFields={canEditCompany}
            canAssignOrgAdmin={canManageMembers}
            canTransferAdmin={canManageMembers}
            actions={{
              updateProfile: routes.admin.organizations.update.href({ id: organization.id }),
              addressUpsert: routes.admin.organizations.addressUpsert.href({ id: organization.id }),
              addressRemove: routes.admin.organizations.addressRemove.href({ id: organization.id }),
              memberInvite: routes.admin.organizations.memberInvite.href({ id: organization.id }),
              memberUpdate: routes.admin.organizations.memberUpdate.href({ id: organization.id }),
              memberRevoke: routes.admin.organizations.memberRevoke.href({ id: organization.id }),
              transferAdmin: routes.admin.organizations.transferAdmin.href({ id: organization.id }),
            }}
          />
        </main>
      </Document>
    )
  }
}
