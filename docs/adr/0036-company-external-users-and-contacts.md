# ADR-0036: Company External Users, Single `org_admin` Governance, and Maritime Contact Directory

- Status: accepted
- Date: 2026-12-08
- Related: ADR-0006 (schema boundaries), ADR-0008 (four-dimension auth), ADR-0014 (audit retention and crypto-shredding), ADR-0017 (caller identity in definer functions), ADR-0018 (delegated organisation administration), ADR-0026 (authorization matrix and segregation of duties), ADR-0028 (canonical party and vessel identity), `docs/plans/auth-implementation-plan.md` (§7.8, Card H-08), `docs/plans/company-external-users-plan.md`

---

## Context

In the current MMS schema and web application:

1. `party.organization` (`db/src/party/main.sql`) captures only `name`, `org_type` (`'company' | 'other'`), `status`, and `responsible_office_unit_id`. It lacks company addresses, general/emergency contact channels, and maritime company identifiers.
2. `iam.org_membership` (`db/src/iam/main.sql`) defines `member_role in ('org_admin', 'requester', 'viewer')` with temporal `[)` validity (`valid tstzrange`) and `revoked_at`, but enforces no per-company cardinality for `org_admin` and carries no contact or maritime designation metadata.
3. `private.my_writable_org_ids()` (`db/src/private/20_caller_and_scope.sql`) treats `org_admin` and `requester` identically. All external user provisioning and membership RPCs (`api.create_external_user`, `api.invite_external_user`, `api.membership_grant`, `api.membership_revoke`, `api.user_suspend`, `api.user_reactivate`) are restricted to `int_coordinator` and `int_sysadmin`.
4. `iam.app_user` stores only `display_name`, `email`, and `preferred_locale`. Neither user accounts nor company memberships store phone numbers, 24/7 emergency reachability, addresses, or maritime statutory designations (e.g., ISM Designated Person Ashore / DPA, ISPS Company Security Officer / CSO, Technical Superintendent, Port Agent), forcing `survey.survey_request` to collect `agent_contact` and `additional_emails` ad hoc per request.
5. `apps/web/app/actions/admin/external-users/controller.tsx` creates standalone external users without linking them to a `party.organization`, and `apps/web/app/actions/admin/organizations/` has no UI for viewing or managing a company's external users or `org_admin`.

In classification society and statutory RO operations (IMO RO Code MSC.349(92), ISM Code, ISPS Code, MLC 2006, SOLAS XI-1/3-1), shipping groups regularly manage multiple Special Purpose Vehicle (SPV) owner companies under one Technical Manager / DOC Company. One external individual therefore needs memberships across multiple organizations, while each company requires clear single-point portal accountability (`org_admin`), non-lockout continuity, 24/7 operational reachability, and strict cross-tenant isolation.

---

## Decision

### 1. Membership Cardinality & Single `org_admin` Governance

1. **Keep `iam.org_membership.member_role` minimal (`'org_admin' | 'requester' | 'viewer'`):**
   - `org_admin`: Authorized company administrator. Holds all `requester` permissions plus delegated user/contact management within that company.
   - `requester`: Authorized to create/submit survey and DOC audit requests, upload documents, and view company/fleet data (`private.my_writable_org_ids()`).
   - `viewer`: Read-only access to the company's vessels, survey requests, certificates, and findings.
   - Do not create database capability roles per maritime job title; keep `ext_user` as the sole external PostgreSQL role.

2. **Enforce at most 1 active `org_admin` per company at the database layer:**
   - Add a temporal GIST exclusion constraint on `iam.org_membership`:
     ```sql
     alter table iam.org_membership
       add constraint org_membership_single_admin_ex
       exclude using gist (org_id with =, valid with &&)
       where (member_role = 'org_admin' and revoked_at is null);
     ```
   - This prevents concurrent or overlapping active `org_admin` assignments for the same `org_id` while permitting scheduled non-overlapping handovers under the R2.5 `[)` range convention.

3. **Prevent Company Lockout via Atomic Handover & Staff Recovery:**
   - An active `org_admin` cannot self-revoke or self-demote via `api.org_member_revoke` or `api.org_member_update`.
   - Transferring `org_admin` must use `api.org_admin_transfer(...)`, which locks the organization and active `org_admin` row (`FOR UPDATE`), closes or demotes the outgoing `org_admin`, and promotes/assigns the incoming `org_admin` in a single transaction.
   - In-scope `int_coordinator` (holding `iam.external_user.create`) and `int_sysadmin` retain recovery authority to assign or transfer `org_admin` with a mandatory documented reason (e.g., verified Company Letter of Authorization) if the sole `org_admin` is unavailable.

### 2. Provisioning & Delegated `org_admin` Authority

1. **Initial Onboarding by Internal Staff:**
   - `int_coordinator` (in-scope of `party.organization.responsible_office_unit_id`) and `int_sysadmin` register companies and assign/invite the initial `org_admin` (plus optional initial `requester`/`viewer` members).
2. **Delegated Self-Service by Active `org_admin`:**
   - Introduce `private.my_admin_org_ids()` returning `org_id[]` where `user_id = private.uid()`, `member_role = 'org_admin'`, `revoked_at is null`, and `valid @> now()`.
   - Within `p_org_id = any (private.my_admin_org_ids())`, an active `org_admin` may:
     - Read the company's member directory and company-scoped contact details (`api.org_members`).
     - Invite colleagues into `p_org_id` as `requester` or `viewer` (`api.org_member_invite`), update non-admin roles (`requester` ↔ `viewer`) and membership contacts (`api.org_member_update`), and revoke a colleague's membership in `p_org_id` (`api.org_member_revoke`).
     - Maintain company addresses (`party.organization_address`) and company general contact info (`party.organization`).
     - Initiate an atomic `org_admin` handover (`api.org_admin_transfer`).
   - Require recent step-up authentication in the BFF (`isStepUpValid(auth, context)` / `iam.session.data.auth.stepUpAt`) for all `org_admin` membership mutations, revocations, and handovers, plus mandatory `p_reason` for audit logging.
3. **Multi-Company Safety Boundaries:**
   - **No global account suspension by `org_admin`:** `org_admin` may only revoke `iam.org_membership` for their own `org_id`; `api.user_suspend` and `api.user_reactivate` on `iam.app_user` remain restricted to `int_coordinator` and `int_sysadmin`.
   - **Anti-email-enumeration on invites:** If an `org_admin` invites an email that already belongs to an active external `iam.app_user` in another company, the RPC must not return the user's cross-company memberships or personal phone details; membership acceptance/activation notifies the user via `core.outbox` and reveals company-scoped details only once active in that company.

### 3. Three-Layer Contact, Address & Maritime Domain Model

Separate personal, company-scoped, and company-entity data to respect multi-company memberships and privacy boundaries:

1. **Company Addresses & General Contacts (`party` schema):**
   - Extend `party.organization` with `primary_email`, `billing_email`, `primary_phone`, `emergency_phone_24h`, `website`, `registration_no`, `tax_id`, and optional `imo_company_number` (validated with the IMO 7-digit check-digit rule when populated, preparing for R9 / ADR-0028).
   - Add `party.organization_address` supporting `address_type in ('registered', 'operations', 'billing')`, structured address lines (`address_line_1`, `address_line_2`, `city`, `state_province`, `postal_code`, `country_code` referencing `core.flag`), `is_primary`, temporal `valid tstzrange`, and audit triggers.
2. **External User Personal Contact (`iam.user_contact`):**
   - 1:1 with `iam.app_user` (`kind = 'external'`), user-owned (`api.my_contact_update`): `salutation`, `mobile_phone`, `alternate_phone`, `timezone` (IANA), and optional personal mailing address (`mailing_address_line_1..2`, `mailing_city`, `mailing_state_province`, `mailing_postal_code`, `mailing_country_code`).
   - Individual named accounts only: shared functional mailboxes must not be provisioned as `iam.app_user` login accounts.
3. **Company-Scoped Membership Contact & Maritime Designation (`iam.org_membership` / `iam.org_membership_profile`):**
   - Bound to the membership (`user_id` within `org_id`):
     - `maritime_designation`: `'dpa' | 'alternate_dpa' | 'cso' | 'technical_superintendent' | 'marine_superintendent' | 'fleet_manager' | 'port_agent' | 'crew_mlc_manager' | 'finance_billing' | 'authorized_signatory' | 'general'`
     - `job_title`, `department`
     - `work_email` *(optional company alias; falls back to `iam.app_user.email`)*
     - `work_phone`, `emergency_phone_24h`
     - `office_address_id` *(nullable FK to `party.organization_address`, matching `org_id`)*, `based_port_code` *(optional UN/LOCODE)*
     - `is_primary_contact boolean not null default false` *(at most one active primary contact per `org_id`)*
     - Notification flags: `notify_survey_updates`, `notify_certificate_alerts`, `notify_billing`
     - `authorization_ref` *(LOA / onboarding verification reference recorded on `org_admin` assignment or transfer)*

### 4. RLS, Retention & Audit Registration

1. **RLS Isolation:**
   - `ext_user` may `SELECT` `party.organization_address`, `iam.org_membership`, and membership contact metadata only where `org_id = any (private.my_org_ids())`.
   - `ext_user` may `SELECT` `iam.user_contact` only for `user_id = private.uid()` or users sharing an active `org_id` in `private.my_org_ids()`.
   - `int_viewer` has no access to external personal contact PII (`iam.user_contact`); operational internal roles (`int_coordinator`, `int_surveyor`, `int_auditor`, `int_manager`, `int_compliance`, `int_sysadmin`) may read company and membership contacts for survey, audit, and compliance operations.
2. **Audit & Retention (ADR-0014):**
   - All new tables attach `private.stamp()` and `private.audit_capture()`.
   - Register `iam.user_contact` (`RC-1`, crypto-shred eligible) and `party.organization_address` (`RC-6`) in `audit_trail.table_retention_policy`, and register new membership/contact event codes in `audit_trail.event_type`.

---

## Consequences

- **Requires `security-review` approval (two reviewers):** Changes touch `iam` / `party` schemas, RLS policies, `SECURITY DEFINER` API functions, and delegated external administration (`org_admin`).
- **Clear accountability without operational lockouts:** Strictly 1 active `org_admin` per company is guaranteed by PostgreSQL while atomic transfer and staff recovery prevent deadlocks during crew/staff turnover.
- **Multi-company clean separation:** A superintendent serving five SPV shipowners keeps one login (`iam.app_user`) and one personal contact record (`iam.user_contact`), with distinct titles, designations, work phones, and roles per company.
- **Unblocks downstream maritime workflows:** Enables structured contact selection in `survey.survey_request` (replacing manual `agent_contact` / `additional_emails` entry) and prepares `party.organization` for R9 canonical party identity (`ADR-0028`).
- **Phased delivery:** Implemented in three layers per `docs/plans/company-external-users-plan.md` (Phase 1: core schema + staff UI; Phase 2: delegated `org_admin` self-service portal; Phase 3: survey notification integration and optional vessel-scoped port agent access).
