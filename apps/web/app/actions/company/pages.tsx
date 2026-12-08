import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  FlagRow,
  MyOrganizationRow,
  OrganizationAddressRow,
  OrganizationRow,
  OrgMemberRow,
} from '@mms/pgrst-client'

import { Document } from '../document.tsx'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  emptyStateStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  pageShellStyle,
  panelCardStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
} from '../theme.ts'
import { routes } from '../../routes.ts'
import { CompanyWorkspaceSections } from '../public/company-workspace.tsx'

export type CompanyPortalProps = {
  csrf: string
  myOrganizations: MyOrganizationRow[]
  activeOrg: OrganizationRow | null
  activeMembership: MyOrganizationRow | null
  addresses: OrganizationAddressRow[]
  members: OrgMemberRow[]
  flags: FlagRow[]
  currentUserId: string
  message?: string
  error?: string
}

const orgTabLinkStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  minBlockSize: '36px',
  padding: '0.4rem 0.85rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  textDecoration: 'none',
  fontSize: '0.88rem',
  fontWeight: 600,
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

const orgTabActiveStyle = css({
  borderColor: 'var(--accent)',
  backgroundColor: 'var(--accent-soft)',
  color: 'var(--accent)',
})

export function CompanyPortalPage(handle: Handle<CompanyPortalProps>) {
  return () => {
    let {
      csrf,
      myOrganizations,
      activeOrg,
      activeMembership,
      addresses,
      members,
      flags,
      currentUserId,
      message,
      error,
    } = handle.props

    let isOrgAdmin = activeMembership?.member_role === 'org_admin'

    return (
      <Document title="My Companies & Contacts | MMS">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">My Companies &amp; Contacts</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>My Companies &amp; Contacts</h1>
              <p mix={heroSubtitleStyle}>
                View your company profile, operational addresses, and maritime contact directory.{' '}
                {isOrgAdmin
                  ? 'As org_admin, you can manage colleagues and company contact records.'
                  : 'Contact your company org_admin to update team permissions.'}
              </p>
            </div>
            <a href={routes.session.profile.href()} mix={secondaryLinkButtonStyle}>
              My Personal Contact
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

          {myOrganizations.length === 0 || !activeOrg || !activeMembership ? (
            <section mix={panelCardStyle}>
              <p mix={emptyStateStyle}>
                Your account is not currently assigned to an active company. Contact your MMS station coordinator.
              </p>
            </section>
          ) : (
            <div>
              {myOrganizations.length > 1 ? (
                <section mix={panelCardStyle}>
                  <div mix={sectionHeaderRowStyle}>
                    <h2 mix={sectionTitleStyle}>Acting For Company</h2>
                    <span mix={badgeToneStyles.info}>{activeMembership.member_role}</span>
                  </div>
                  <div mix={actionGroupStyle}>
                    {myOrganizations.map((org) => (
                      <a
                        key={org.org_id}
                        href={`${routes.company.index.href()}?org_id=${encodeURIComponent(org.org_id)}`}
                        mix={
                          org.org_id === activeOrg.id
                            ? [orgTabLinkStyle, orgTabActiveStyle]
                            : orgTabLinkStyle
                        }
                      >
                        {org.org_name} ({org.member_role})
                      </a>
                    ))}
                  </div>
                </section>
              ) : null}

              <CompanyWorkspaceSections
                csrf={csrf}
                organization={activeOrg}
                addresses={addresses}
                members={members}
                flags={flags}
                mode="portal"
                canManageProfile={isOrgAdmin}
                canManageMembers={isOrgAdmin}
                canEditMasterFields={false}
                canAssignOrgAdmin={false}
                canTransferAdmin={isOrgAdmin}
                currentUserId={currentUserId}
                actions={{
                  updateProfile: routes.company.update.href(),
                  addressUpsert: routes.company.addressUpsert.href(),
                  addressRemove: routes.company.addressRemove.href(),
                  memberInvite: routes.company.memberInvite.href(),
                  memberUpdate: routes.company.memberUpdate.href(),
                  memberRevoke: routes.company.memberRevoke.href(),
                  transferAdmin: routes.company.transferAdmin.href(),
                }}
              />
            </div>
          )}
        </main>
      </Document>
    )
  }
}
