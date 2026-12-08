import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  FlagRow,
  OrganizationAddressRow,
  OrganizationRow,
  OrgMemberRow,
} from '@mms/pgrst-client'

import {
  actionGroupStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  formGridStyle,
  hintTextStyle,
  inputFieldStyle,
  monoTextStyle,
  mutedNoteStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  subMetaStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../theme.ts'
import {
  ADDRESS_TYPES,
  DELEGATED_MEMBER_ROLES,
  designationLabel,
  MARITIME_DESIGNATIONS,
  MEMBER_ROLES,
} from './company-form-parsers.ts'

export type CompanyWorkspaceActions = {
  updateProfile: string
  addressUpsert: string
  addressRemove: string
  memberInvite: string
  memberUpdate: string
  memberRevoke: string
  transferAdmin: string
}

export type CompanyWorkspaceProps = {
  csrf: string
  organization: OrganizationRow
  addresses: OrganizationAddressRow[]
  members: OrgMemberRow[]
  flags: FlagRow[]
  actions: CompanyWorkspaceActions
  mode: 'admin' | 'portal'
  canManageProfile: boolean
  canManageMembers: boolean
  canEditMasterFields: boolean
  canAssignOrgAdmin: boolean
  canTransferAdmin: boolean
  currentUserId?: string
}

const checkboxRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.75rem 1.25rem',
  marginBlockEnd: '1rem',
})

const checkboxLabelStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.45rem',
  fontSize: '0.88rem',
  fontWeight: 500,
  cursor: 'pointer',
})

const inlineStackStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.5rem',
})

const compactInputStyle = css({
  minBlockSize: '32px',
  padding: '0.3rem 0.55rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.85rem',
})

const inlineFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.45rem',
})

const warnBoxStyle = css({
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--warn-line)',
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  marginBottom: '1rem',
})

const adminCardStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.75rem',
  padding: '0.9rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  marginBottom: '1rem',
})

const subSectionTitleStyle = css({
  margin: '1.25rem 0 0.75rem',
  fontSize: '0.98rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

function roleBadgeTone(role: string): keyof typeof badgeToneStyles {
  if (role === 'org_admin') return 'info'
  if (role === 'requester') return 'success'
  return 'neutral'
}

function statusBadgeTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'active') return 'success'
  if (status === 'invited') return 'warn'
  if (status === 'suspended') return 'danger'
  return 'neutral'
}

export function CompanyWorkspaceSections(handle: Handle<CompanyWorkspaceProps>) {
  return () => {
    let {
      csrf,
      organization,
      addresses,
      members,
      flags,
      actions,
      mode,
      canManageProfile,
      canManageMembers,
      canEditMasterFields,
      canAssignOrgAdmin,
      canTransferAdmin,
      currentUserId,
    } = handle.props

    let activeAdmin = members.find((m) => m.member_role === 'org_admin')
    let transferCandidates = members.filter(
      (m) => m.member_role !== 'org_admin' && (mode === 'admin' || m.user_status === 'active'),
    )
    let roleOptions = canAssignOrgAdmin && !activeAdmin ? MEMBER_ROLES : DELEGATED_MEMBER_ROLES

    return (
      <div>
        <section mix={panelCardStyle}>
          <div mix={sectionHeaderRowStyle}>
            <h2 mix={sectionTitleStyle}>Designated Company Administrator (org_admin)</h2>
            {activeAdmin ? (
              <span mix={badgeToneStyles.info}>1 active org_admin</span>
            ) : (
              <span mix={badgeToneStyles.warn}>Unassigned</span>
            )}
          </div>

          {activeAdmin ? (
            <div mix={adminCardStyle}>
              <div>
                <strong>{activeAdmin.display_name}</strong>{' '}
                <span mix={monoTextStyle}>({activeAdmin.work_email ?? activeAdmin.login_email})</span>
                <span mix={subMetaStyle}>
                  {designationLabel(activeAdmin.maritime_designation)}
                  {activeAdmin.job_title ? ` · ${activeAdmin.job_title}` : ''}
                  {activeAdmin.work_phone || activeAdmin.emergency_phone_24h
                    ? ` · Tel: ${activeAdmin.work_phone ?? activeAdmin.emergency_phone_24h}`
                    : ''}
                  {activeAdmin.authorization_ref ? ` · Auth Ref: ${activeAdmin.authorization_ref}` : ''}
                </span>
              </div>
              <span mix={badgeToneStyles[statusBadgeTone(activeAdmin.user_status)]}>
                {activeAdmin.user_status}
              </span>
            </div>
          ) : (
            <p mix={warnBoxStyle}>
              No active <code>org_admin</code> is assigned to this company yet. Assign an{' '}
              <code>org_admin</code> below so the company has an authorized portal administrator.
            </p>
          )}

          {canTransferAdmin && transferCandidates.length > 0 ? (
            <form method="post" action={actions.transferAdmin}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="org_id" value={organization.id} />
              <h3 mix={subSectionTitleStyle}>
                {activeAdmin ? 'Transfer org_admin Role' : 'Promote Member to org_admin'}
              </h3>
              <div mix={formGridStyle}>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="transfer-new-admin" mix={fieldLabelStyle}>
                    New org_admin Member
                  </label>
                  <select id="transfer-new-admin" name="new_admin_user_id" required mix={inputFieldStyle}>
                    {transferCandidates.map((m) => (
                      <option key={m.user_id} value={m.user_id}>
                        {m.display_name} ({m.login_email}) — {m.member_role}
                      </option>
                    ))}
                  </select>
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="transfer-auth-ref" mix={fieldLabelStyle}>
                    Authorization / LOA Reference
                  </label>
                  <input
                    id="transfer-auth-ref"
                    type="text"
                    name="authorization_ref"
                    maxLength={120}
                    placeholder="e.g. LOA-2026-041"
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="transfer-reason" mix={fieldLabelStyle}>
                    Transfer Reason *
                  </label>
                  <input
                    id="transfer-reason"
                    type="text"
                    name="reason"
                    required
                    minLength={3}
                    maxLength={200}
                    defaultValue="Designated company org_admin handover"
                    mix={inputFieldStyle}
                  />
                </div>
              </div>
              <div mix={checkboxRowStyle}>
                <label mix={checkboxLabelStyle}>
                  <input type="checkbox" name="keep_previous_as_requester" value="true" defaultChecked />
                  Keep outgoing org_admin as requester
                </label>
              </div>
              <button type="submit" mix={compactSecondaryButtonStyle}>
                {activeAdmin ? 'Transfer org_admin' : 'Assign org_admin'}
              </button>
            </form>
          ) : null}
        </section>

        <section mix={panelCardStyle}>
          <div mix={sectionHeaderRowStyle}>
            <h2 mix={sectionTitleStyle}>Company Profile &amp; Contact Channels</h2>
            {organization.imo_company_number ? (
              <span mix={badgeToneStyles.neutral}>IMO {organization.imo_company_number}</span>
            ) : null}
          </div>

          {canManageProfile ? (
            <form method="post" action={actions.updateProfile}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="org_id" value={organization.id} />
              <div mix={formGridStyle}>
                {canEditMasterFields ? (
                  <div mix={fieldGroupStyle}>
                    <label htmlFor="org-profile-name" mix={fieldLabelStyle}>
                      Company Legal Name *
                    </label>
                    <input
                      id="org-profile-name"
                      type="text"
                      name="name"
                      required
                      maxLength={200}
                      defaultValue={organization.name}
                      mix={inputFieldStyle}
                    />
                  </div>
                ) : null}
                {canEditMasterFields ? (
                  <div mix={fieldGroupStyle}>
                    <label htmlFor="org-profile-imo" mix={fieldLabelStyle}>
                      IMO Company Number (7 digits)
                    </label>
                    <input
                      id="org-profile-imo"
                      type="text"
                      name="imo_company_number"
                      maxLength={7}
                      pattern="[0-9]{7}"
                      placeholder="e.g. 1234567"
                      defaultValue={organization.imo_company_number ?? ''}
                      mix={inputFieldStyle}
                    />
                  </div>
                ) : null}
                <div mix={fieldGroupStyle}>
                  <label htmlFor="org-profile-email" mix={fieldLabelStyle}>
                    Primary Operations Email
                  </label>
                  <input
                    id="org-profile-email"
                    type="email"
                    name="primary_email"
                    maxLength={254}
                    defaultValue={organization.primary_email ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="org-profile-billing-email" mix={fieldLabelStyle}>
                    Billing / Accounts Email
                  </label>
                  <input
                    id="org-profile-billing-email"
                    type="email"
                    name="billing_email"
                    maxLength={254}
                    defaultValue={organization.billing_email ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="org-profile-phone" mix={fieldLabelStyle}>
                    Primary Phone
                  </label>
                  <input
                    id="org-profile-phone"
                    type="tel"
                    name="primary_phone"
                    maxLength={40}
                    defaultValue={organization.primary_phone ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="org-profile-emergency" mix={fieldLabelStyle}>
                    24/7 Emergency Phone
                  </label>
                  <input
                    id="org-profile-emergency"
                    type="tel"
                    name="emergency_phone_24h"
                    maxLength={40}
                    defaultValue={organization.emergency_phone_24h ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="org-profile-website" mix={fieldLabelStyle}>
                    Website
                  </label>
                  <input
                    id="org-profile-website"
                    type="text"
                    name="website"
                    maxLength={200}
                    defaultValue={organization.website ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="org-profile-reg" mix={fieldLabelStyle}>
                    Company Registration No.
                  </label>
                  <input
                    id="org-profile-reg"
                    type="text"
                    name="registration_no"
                    maxLength={80}
                    defaultValue={organization.registration_no ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="org-profile-tax" mix={fieldLabelStyle}>
                    Tax / VAT ID
                  </label>
                  <input
                    id="org-profile-tax"
                    type="text"
                    name="tax_id"
                    maxLength={80}
                    defaultValue={organization.tax_id ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="org-profile-reason" mix={fieldLabelStyle}>
                    Audit Reason
                  </label>
                  <input
                    id="org-profile-reason"
                    type="text"
                    name="reason"
                    maxLength={200}
                    defaultValue="Updated company contact profile"
                    mix={inputFieldStyle}
                  />
                </div>
              </div>
              <button type="submit" mix={primaryLinkButtonStyle}>
                Save Company Profile
              </button>
            </form>
          ) : (
            <div mix={formGridStyle}>
              <div>
                <strong>Primary Email:</strong> {organization.primary_email ?? '—'}
              </div>
              <div>
                <strong>Primary Phone:</strong> {organization.primary_phone ?? '—'}
              </div>
              <div>
                <strong>24/7 Emergency:</strong> {organization.emergency_phone_24h ?? '—'}
              </div>
              <div>
                <strong>Billing Email:</strong> {organization.billing_email ?? '—'}
              </div>
            </div>
          )}
        </section>

        <section mix={panelCardStyle}>
          <div mix={sectionHeaderRowStyle}>
            <h2 mix={sectionTitleStyle}>
              Company Addresses <span mix={countPillStyle}>{addresses.length}</span>
            </h2>
          </div>
          {addresses.length === 0 ? (
            <p mix={emptyStateStyle}>No registered, operational, or billing addresses recorded yet.</p>
          ) : (
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th scope="col" mix={tableThStyle}>Type</th>
                    <th scope="col" mix={tableThStyle}>Address</th>
                    <th scope="col" mix={tableThStyle}>Country</th>
                    {canManageProfile ? <th scope="col" mix={tableThStyle}>Action</th> : null}
                  </tr>
                </thead>
                <tbody>
                  {addresses.map((addr) => (
                    <tr key={addr.id} mix={tableTrStyle}>
                      <td mix={tableTdBoldStyle}>
                        {addr.address_type}
                        {addr.is_primary ? (
                          <span mix={subMetaStyle}>Primary</span>
                        ) : null}
                      </td>
                      <td mix={tableTdStyle}>
                        {addr.address_line_1}
                        {addr.address_line_2 ? `, ${addr.address_line_2}` : ''}
                        <span mix={subMetaStyle}>
                          {addr.city}
                          {addr.state_province ? `, ${addr.state_province}` : ''}
                          {addr.postal_code ? ` ${addr.postal_code}` : ''}
                        </span>
                      </td>
                      <td mix={tableTdStyle}>
                        {addr.country_name ?? addr.country_code}
                      </td>
                      {canManageProfile ? (
                        <td mix={tableTdStyle}>
                          <form method="post" action={actions.addressRemove}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="org_id" value={organization.id} />
                            <input type="hidden" name="address_id" value={addr.id} />
                            <input type="hidden" name="reason" value="Removed company address" />
                            <button type="submit" mix={compactDangerButtonStyle}>
                              Remove
                            </button>
                          </form>
                        </td>
                      ) : null}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}

          {canManageProfile ? (
            <form method="post" action={actions.addressUpsert}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="org_id" value={organization.id} />
              <h3 mix={subSectionTitleStyle}>Add Address</h3>
              <div mix={formGridStyle}>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="addr-type" mix={fieldLabelStyle}>Address Type *</label>
                  <select id="addr-type" name="address_type" required mix={inputFieldStyle}>
                    {ADDRESS_TYPES.map((t) => (
                      <option key={t} value={t}>
                        {t}
                      </option>
                    ))}
                  </select>
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="addr-line1" mix={fieldLabelStyle}>Address Line 1 *</label>
                  <input id="addr-line1" type="text" name="address_line_1" required maxLength={200} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="addr-line2" mix={fieldLabelStyle}>Address Line 2</label>
                  <input id="addr-line2" type="text" name="address_line_2" maxLength={200} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="addr-city" mix={fieldLabelStyle}>City *</label>
                  <input id="addr-city" type="text" name="city" required maxLength={120} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="addr-state" mix={fieldLabelStyle}>State / Province</label>
                  <input id="addr-state" type="text" name="state_province" maxLength={120} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="addr-postal" mix={fieldLabelStyle}>Postal Code</label>
                  <input id="addr-postal" type="text" name="postal_code" maxLength={40} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="addr-country" mix={fieldLabelStyle}>Country / Flag *</label>
                  <select id="addr-country" name="country_code" required defaultValue="SG" mix={inputFieldStyle}>
                    {flags.map((f) => (
                      <option key={f.code} value={f.code}>
                        {f.fullname} ({f.code})
                      </option>
                    ))}
                  </select>
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="addr-reason" mix={fieldLabelStyle}>Reason</label>
                  <input id="addr-reason" type="text" name="reason" maxLength={200} defaultValue="Added company address" mix={inputFieldStyle} />
                </div>
              </div>
              <div mix={checkboxRowStyle}>
                <label mix={checkboxLabelStyle}>
                  <input type="checkbox" name="is_primary" value="true" defaultChecked />
                  Primary address for this type
                </label>
              </div>
              <button type="submit" mix={compactSecondaryButtonStyle}>
                Save Address
              </button>
            </form>
          ) : null}
        </section>

        <section mix={panelCardStyle}>
          <div mix={sectionHeaderRowStyle}>
            <h2 mix={sectionTitleStyle}>
              Company External Users &amp; Maritime Contacts{' '}
              <span mix={countPillStyle}>{members.length}</span>
            </h2>
          </div>
          <p mix={hintTextStyle}>
            Each company holds at most one active <code>org_admin</code> and any number of{' '}
            <code>requester</code> or <code>viewer</code> contacts with maritime designations (DPA, CSO, Superintendent, Port Agent).
          </p>

          {members.length === 0 ? (
            <p mix={emptyStateStyle}>No external users assigned to this company yet.</p>
          ) : (
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th scope="col" mix={tableThStyle}>User &amp; Status</th>
                    <th scope="col" mix={tableThStyle}>Role &amp; Designation</th>
                    <th scope="col" mix={tableThStyle}>Contact Info</th>
                    {canManageMembers ? <th scope="col" mix={tableThStyle}>Manage</th> : null}
                  </tr>
                </thead>
                <tbody>
                  {members.map((m) => {
                    let isSelf = currentUserId === m.user_id
                    let isOrgAdmin = m.member_role === 'org_admin'
                    let canRevokeThis =
                      canManageMembers && (mode === 'admin' || (!isSelf && !isOrgAdmin))
                    return (
                      <tr key={m.membership_id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          {m.salutation ? `${m.salutation} ` : ''}
                          {m.display_name}
                          <span mix={subMetaStyle}>{m.login_email}</span>
                          <div mix={actionGroupStyle}>
                            <span mix={badgeToneStyles[statusBadgeTone(m.user_status)]}>
                              {m.user_status}
                            </span>
                            {m.is_primary_contact ? (
                              <span mix={badgeToneStyles.info}>Primary Contact</span>
                            ) : null}
                          </div>
                        </td>
                        <td mix={tableTdStyle}>
                          <span mix={badgeToneStyles[roleBadgeTone(m.member_role)]}>
                            {m.member_role}
                          </span>
                          <span mix={subMetaStyle}>
                            {designationLabel(m.maritime_designation)}
                            {m.job_title ? ` · ${m.job_title}` : ''}
                            {m.department ? ` (${m.department})` : ''}
                          </span>
                        </td>
                        <td mix={tableTdStyle}>
                          {m.work_email ? <div>Work: {m.work_email}</div> : null}
                          {m.work_phone ? <div>Tel: {m.work_phone}</div> : null}
                          {m.emergency_phone_24h ? <div>24h: {m.emergency_phone_24h}</div> : null}
                          {m.mobile_phone ? <div>Mob: {m.mobile_phone}</div> : null}
                          {m.based_port_code ? <div>Port: {m.based_port_code}</div> : null}
                          <span mix={subMetaStyle}>TZ: {m.timezone}</span>
                        </td>
                        {canManageMembers ? (
                          <td mix={tableTdStyle}>
                            <div mix={inlineStackStyle}>
                              <form method="post" action={actions.memberUpdate} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="org_id" value={organization.id} />
                                <input type="hidden" name="membership_id" value={m.membership_id} />
                                {!isOrgAdmin ? (
                                  <select
                                    name="member_role"
                                    aria-label={`Role for ${m.display_name}`}
                                    defaultValue={m.member_role}
                                    mix={compactInputStyle}
                                  >
                                    {DELEGATED_MEMBER_ROLES.map((r) => (
                                      <option key={r} value={r}>
                                        {r}
                                      </option>
                                    ))}
                                  </select>
                                ) : null}
                                <select
                                  name="maritime_designation"
                                  aria-label={`Designation for ${m.display_name}`}
                                  defaultValue={m.maritime_designation}
                                  mix={compactInputStyle}
                                >
                                  {MARITIME_DESIGNATIONS.map((d) => (
                                    <option key={d.value} value={d.value}>
                                      {d.label}
                                    </option>
                                  ))}
                                </select>
                                <input
                                  type="text"
                                  name="work_phone"
                                  placeholder="Work phone"
                                  defaultValue={m.work_phone ?? ''}
                                  aria-label={`Work phone for ${m.display_name}`}
                                  mix={compactInputStyle}
                                />
                                <input
                                  type="text"
                                  name="emergency_phone_24h"
                                  placeholder="24h emergency"
                                  defaultValue={m.emergency_phone_24h ?? ''}
                                  aria-label={`Emergency phone for ${m.display_name}`}
                                  mix={compactInputStyle}
                                />
                                <input
                                  type="hidden"
                                  name="job_title"
                                  value={m.job_title ?? ''}
                                />
                                <input
                                  type="hidden"
                                  name="department"
                                  value={m.department ?? ''}
                                />
                                <input
                                  type="hidden"
                                  name="work_email"
                                  value={m.work_email ?? ''}
                                />
                                <input
                                  type="hidden"
                                  name="based_port_code"
                                  value={m.based_port_code ?? ''}
                                />
                                {m.is_primary_contact ? (
                                  <input type="hidden" name="is_primary_contact" value="true" />
                                ) : null}
                                {m.notify_survey_updates ? (
                                  <input type="hidden" name="notify_survey_updates" value="true" />
                                ) : null}
                                {m.notify_certificate_alerts ? (
                                  <input type="hidden" name="notify_certificate_alerts" value="true" />
                                ) : null}
                                {m.notify_billing ? (
                                  <input type="hidden" name="notify_billing" value="true" />
                                ) : null}
                                <button type="submit" mix={compactSecondaryButtonStyle}>
                                  Update
                                </button>
                              </form>

                              {canRevokeThis ? (
                                <form method="post" action={actions.memberRevoke} mix={inlineFormStyle}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="org_id" value={organization.id} />
                                  <input type="hidden" name="membership_id" value={m.membership_id} />
                                  <input
                                    type="text"
                                    name="reason"
                                    required
                                    minLength={3}
                                    defaultValue="Access no longer required"
                                    aria-label={`Revoke reason for ${m.display_name}`}
                                    mix={compactInputStyle}
                                  />
                                  <button type="submit" mix={compactDangerButtonStyle}>
                                    Revoke
                                  </button>
                                </form>
                              ) : null}
                            </div>
                          </td>
                        ) : null}
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          )}

          {canManageMembers ? (
            <form method="post" action={actions.memberInvite}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="org_id" value={organization.id} />
              <h3 mix={subSectionTitleStyle}>Add or Invite External User</h3>
              <p mix={mutedNoteStyle}>
                If an external account already exists for this email, it will be linked to this company without creating a duplicate login.
              </p>
              <div mix={formGridStyle}>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-email" mix={fieldLabelStyle}>Email *</label>
                  <input id="invite-email" type="email" name="email" required maxLength={254} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-name" mix={fieldLabelStyle}>Full Name *</label>
                  <input id="invite-name" type="text" name="display_name" required maxLength={100} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-role" mix={fieldLabelStyle}>Company Role *</label>
                  <select
                    id="invite-role"
                    name="member_role"
                    required
                    defaultValue={canAssignOrgAdmin && !activeAdmin ? 'org_admin' : 'requester'}
                    mix={inputFieldStyle}
                  >
                    {roleOptions.map((r) => (
                      <option key={r} value={r}>
                        {r}
                      </option>
                    ))}
                  </select>
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-designation" mix={fieldLabelStyle}>Maritime Designation *</label>
                  <select id="invite-designation" name="maritime_designation" required defaultValue="technical_superintendent" mix={inputFieldStyle}>
                    {MARITIME_DESIGNATIONS.map((d) => (
                      <option key={d.value} value={d.value}>
                        {d.label}
                      </option>
                    ))}
                  </select>
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-title" mix={fieldLabelStyle}>Job Title</label>
                  <input id="invite-title" type="text" name="job_title" maxLength={120} placeholder="e.g. Fleet Superintendent" mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-dept" mix={fieldLabelStyle}>Department</label>
                  <input id="invite-dept" type="text" name="department" maxLength={120} placeholder="e.g. Technical / HSSEQ" mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-work-phone" mix={fieldLabelStyle}>Work Phone</label>
                  <input id="invite-work-phone" type="tel" name="work_phone" maxLength={40} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-emergency-phone" mix={fieldLabelStyle}>24/7 Emergency Phone</label>
                  <input id="invite-emergency-phone" type="tel" name="emergency_phone_24h" maxLength={40} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-mobile" mix={fieldLabelStyle}>Mobile Phone</label>
                  <input id="invite-mobile" type="tel" name="mobile_phone" maxLength={40} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-work-email" mix={fieldLabelStyle}>Company Work Email (optional alias)</label>
                  <input id="invite-work-email" type="email" name="work_email" maxLength={254} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-port" mix={fieldLabelStyle}>Based Port (UN/LOCODE)</label>
                  <input id="invite-port" type="text" name="based_port_code" maxLength={10} placeholder="e.g. CNSHA" mix={inputFieldStyle} />
                </div>
                {addresses.length > 0 ? (
                  <div mix={fieldGroupStyle}>
                    <label htmlFor="invite-office-addr" mix={fieldLabelStyle}>Office Address</label>
                    <select id="invite-office-addr" name="office_address_id" mix={inputFieldStyle}>
                      <option value="">Default / Unspecified</option>
                      {addresses.map((a) => (
                        <option key={a.id} value={a.id}>
                          [{a.address_type}] {a.address_line_1}, {a.city}
                        </option>
                      ))}
                    </select>
                  </div>
                ) : null}
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-auth-ref" mix={fieldLabelStyle}>Authorization / LOA Ref</label>
                  <input id="invite-auth-ref" type="text" name="authorization_ref" maxLength={120} mix={inputFieldStyle} />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-reason" mix={fieldLabelStyle}>Onboarding Reason *</label>
                  <input
                    id="invite-reason"
                    type="text"
                    name="reason"
                    required
                    minLength={3}
                    maxLength={200}
                    defaultValue="Company portal onboarding"
                    mix={inputFieldStyle}
                  />
                </div>
              </div>
              <div mix={checkboxRowStyle}>
                <label mix={checkboxLabelStyle}>
                  <input type="checkbox" name="is_primary_contact" value="true" />
                  Primary Operational Contact
                </label>
                <label mix={checkboxLabelStyle}>
                  <input type="checkbox" name="notify_survey_updates" value="true" defaultChecked />
                  Survey Updates
                </label>
                <label mix={checkboxLabelStyle}>
                  <input type="checkbox" name="notify_certificate_alerts" value="true" defaultChecked />
                  Certificate &amp; Finding Alerts
                </label>
                <label mix={checkboxLabelStyle}>
                  <input type="checkbox" name="notify_billing" value="true" />
                  Billing Notices
                </label>
              </div>
              <button type="submit" mix={primaryLinkButtonStyle}>
                Add &amp; Invite User
              </button>
            </form>
          ) : null}
        </section>
      </div>
    )
  }
}
