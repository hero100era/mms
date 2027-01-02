import {
  optionalText,
  optionalUuid,
  requireBoundedReason,
  requireEmail,
  requireEnum,
  requireText,
  requireUuid,
  ValidationError,
} from '../validation.ts'

export const MEMBER_ROLES = ['org_admin', 'requester', 'viewer'] as const
export const DELEGATED_MEMBER_ROLES = ['requester', 'viewer'] as const
export const ADDRESS_TYPES = ['registered', 'operations', 'billing'] as const

export const MARITIME_DESIGNATIONS = [
  { value: 'dpa', label: 'DPA (Designated Person Ashore)' },
  { value: 'alternate_dpa', label: 'Alternate DPA' },
  { value: 'cso', label: 'CSO (Company Security Officer)' },
  { value: 'technical_superintendent', label: 'Technical Superintendent' },
  { value: 'marine_superintendent', label: 'Marine Superintendent' },
  { value: 'fleet_manager', label: 'Fleet Manager' },
  { value: 'port_agent', label: 'Port Agent' },
  { value: 'crew_mlc_manager', label: 'Crew / MLC Manager' },
  { value: 'finance_billing', label: 'Finance / Billing' },
  { value: 'authorized_signatory', label: 'Authorized Signatory' },
  { value: 'general', label: 'General Contact' },
] as const

export const MARITIME_DESIGNATION_VALUES = MARITIME_DESIGNATIONS.map((d) => d.value)

export function designationLabel(code: string): string {
  return MARITIME_DESIGNATIONS.find((d) => d.value === code)?.label ?? code
}

export function optionalEmailField(form: FormData, name: string): string | null {
  let raw = optionalText(form, name, 254)
  if (!raw) return null
  let normalized = raw.toLowerCase()
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(normalized)) {
    throw new ValidationError({ [name]: 'Invalid email address format' })
  }
  return normalized
}

export function isTruthyFormFlag(form: FormData, name: string): boolean {
  let raw = form.get(name)
  if (typeof raw !== 'string') return false
  let v = raw.trim().toLowerCase()
  return v === 'true' || v === '1' || v === 'on' || v === 'yes'
}

export function parseOrgProfileForm(form: FormData, allowMasterFields: boolean) {
  let name = allowMasterFields ? optionalText(form, 'name', 200) : null
  let imo = allowMasterFields ? optionalText(form, 'imo_company_number', 7) : null
  if (imo && !/^[0-9]{7}$/.test(imo)) {
    throw new ValidationError({ imo_company_number: 'IMO company number must be 7 digits' })
  }
  return {
    p_name: name,
    p_imo_company_number: imo,
    p_primary_email: optionalEmailField(form, 'primary_email'),
    p_billing_email: optionalEmailField(form, 'billing_email'),
    p_primary_phone: optionalText(form, 'primary_phone', 40),
    p_emergency_phone_24h: optionalText(form, 'emergency_phone_24h', 40),
    p_website: optionalText(form, 'website', 200),
    p_registration_no: optionalText(form, 'registration_no', 80),
    p_tax_id: optionalText(form, 'tax_id', 80),
    p_reason: optionalText(form, 'reason', 200) ?? 'Updated company profile',
  }
}

export function parseAddressForm(form: FormData) {
  let addressType = requireEnum(form, 'address_type', ADDRESS_TYPES)
  let line1 = requireText(form, 'address_line_1', { minLength: 1, maxLength: 200 })
  let line2 = optionalText(form, 'address_line_2', 200)
  let city = requireText(form, 'city', { minLength: 1, maxLength: 120 })
  let state = optionalText(form, 'state_province', 120)
  let postal = optionalText(form, 'postal_code', 40)
  let country = requireText(form, 'country_code', { minLength: 2, maxLength: 3 }).toUpperCase()
  let addressId = optionalUuid(form, 'address_id')
  let isPrimary = isTruthyFormFlag(form, 'is_primary')
  let reason = optionalText(form, 'reason', 200) ?? 'Updated company address'

  return {
    p_address_type: addressType,
    p_address_line_1: line1,
    p_address_line_2: line2,
    p_city: city,
    p_state_province: state,
    p_postal_code: postal,
    p_country_code: country,
    p_is_primary: isPrimary,
    p_address_id: addressId,
    p_reason: reason,
  }
}

export function parseMemberInviteForm(form: FormData, allowOrgAdmin: boolean) {
  let email = requireEmail(form, 'email')
  let displayName = requireText(form, 'display_name', { minLength: 1, maxLength: 100 })
  let memberRole = allowOrgAdmin
    ? requireEnum(form, 'member_role', MEMBER_ROLES)
    : requireEnum(form, 'member_role', DELEGATED_MEMBER_ROLES)
  let maritimeDesignation = requireEnum(
    form,
    'maritime_designation',
    MARITIME_DESIGNATION_VALUES as unknown as readonly string[],
  )
  let reason = requireBoundedReason(form, 'reason', 3, 200)
  return {
    p_email: email,
    p_display_name: displayName,
    p_member_role: memberRole,
    p_maritime_designation: maritimeDesignation,
    p_job_title: optionalText(form, 'job_title', 120),
    p_department: optionalText(form, 'department', 120),
    p_work_email: optionalEmailField(form, 'work_email'),
    p_work_phone: optionalText(form, 'work_phone', 40),
    p_emergency_phone_24h: optionalText(form, 'emergency_phone_24h', 40),
    p_mobile_phone: optionalText(form, 'mobile_phone', 40),
    p_salutation: optionalText(form, 'salutation', 30),
    p_timezone: optionalText(form, 'timezone', 64) ?? 'UTC',
    p_office_address_id: optionalUuid(form, 'office_address_id'),
    p_based_port_code: optionalText(form, 'based_port_code', 10)?.toUpperCase() ?? null,
    p_is_primary_contact: isTruthyFormFlag(form, 'is_primary_contact'),
    p_notify_survey_updates: form.has('notify_survey_updates')
      ? isTruthyFormFlag(form, 'notify_survey_updates')
      : true,
    p_notify_certificate_alerts: form.has('notify_certificate_alerts')
      ? isTruthyFormFlag(form, 'notify_certificate_alerts')
      : true,
    p_notify_billing: isTruthyFormFlag(form, 'notify_billing'),
    p_authorization_ref: optionalText(form, 'authorization_ref', 120),
    p_reason: reason,
  }
}

export function parseMemberUpdateForm(form: FormData) {
  let membershipId = requireUuid(form, 'membership_id')
  let rawRole = optionalText(form, 'member_role', 30)
  let memberRole = rawRole
    ? requireEnum(form, 'member_role', DELEGATED_MEMBER_ROLES)
    : null
  let rawDesignation = optionalText(form, 'maritime_designation', 50)
  let maritimeDesignation = rawDesignation
    ? requireEnum(
        form,
        'maritime_designation',
        MARITIME_DESIGNATION_VALUES as unknown as readonly string[],
      )
    : null
  let reason = optionalText(form, 'reason', 200) ?? 'Updated company member details'

  return {
    p_membership_id: membershipId,
    p_member_role: memberRole,
    p_maritime_designation: maritimeDesignation,
    p_job_title: optionalText(form, 'job_title', 120) ?? '',
    p_department: optionalText(form, 'department', 120) ?? '',
    p_work_email: optionalEmailField(form, 'work_email') ?? '',
    p_work_phone: optionalText(form, 'work_phone', 40) ?? '',
    p_emergency_phone_24h: optionalText(form, 'emergency_phone_24h', 40) ?? '',
    p_office_address_id: optionalUuid(form, 'office_address_id'),
    p_based_port_code: optionalText(form, 'based_port_code', 10)?.toUpperCase() ?? '',
    p_is_primary_contact: isTruthyFormFlag(form, 'is_primary_contact'),
    p_notify_survey_updates: isTruthyFormFlag(form, 'notify_survey_updates'),
    p_notify_certificate_alerts: isTruthyFormFlag(form, 'notify_certificate_alerts'),
    p_notify_billing: isTruthyFormFlag(form, 'notify_billing'),
    p_authorization_ref: optionalText(form, 'authorization_ref', 120) ?? '',
    p_reason: reason,
  }
}

export function parseTransferAdminForm(form: FormData) {
  return {
    p_new_admin_user_id: requireUuid(form, 'new_admin_user_id'),
    p_keep_previous_as_requester: form.has('keep_previous_as_requester')
      ? isTruthyFormFlag(form, 'keep_previous_as_requester')
      : true,
    p_authorization_ref: optionalText(form, 'authorization_ref', 120),
    p_reason: requireBoundedReason(form, 'reason', 3, 200),
  }
}

export function mapCompanyActionError(error: unknown, fallback: string): string {
  let msg = typeof (error as { message?: unknown })?.message === 'string'
    ? (error as { message: string }).message
    : ''
  if (msg.includes('org_admin_already_exists') || msg.includes('org_membership_single_admin_ex')) {
    return 'This company already has an active org_admin. Use Transfer org_admin to reassign it.'
  }
  if (msg.includes('invalid_imo_company_number')) {
    return 'Invalid IMO company number. It must be 7 digits and pass the IMO check-digit calculation.'
  }
  if (msg.includes('membership_already_exists')) {
    return 'This user already holds an active membership in this company.'
  }
  if (msg.includes('cannot_revoke_own_org_admin')) {
    return 'The active org_admin cannot be revoked directly. Transfer org_admin to another member first.'
  }
  if (msg.includes('use_org_admin_transfer')) {
    return 'To change the org_admin role, use Transfer org_admin.'
  }
  if (msg.includes('target_must_be_active_org_member')) {
    return 'You can only transfer org_admin to an active member of this company.'
  }
  if (msg.includes('organization_name_change_requires_staff') || msg.includes('imo_company_number_change_requires_staff')) {
    return 'Only MMS staff may change the legal company name or IMO company number.'
  }
  if (msg.includes('organization_already_exists')) {
    return 'An active company with this name or IMO number already exists.'
  }
  if (msg.includes('out_of_scope')) {
    return 'This office change is outside your scope. Assigning an unassigned company, clearing a responsible office, or moving a company outside your region requires global scope or a system administrator.'
  }
  return fallback
}
