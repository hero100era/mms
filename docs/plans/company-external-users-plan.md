# Implementation Plan: Company External Users, Single `org_admin` & Maritime Contact Directory

- **Governing ADR:** [ADR-0036 (Proposed)](../adr/0036-company-external-users-and-contacts.md)
- **Status:** Proposed (awaiting ADR & `security-review` sign-off)
- **Scope:** `db/src/` (`party`, `iam`, `private`, `api`, `seed`), `db/tests/`, `packages/pgrst-client/`, `apps/web/`

---

## 1. Phase Breakdown (Layered Growth)

### Phase 1: Core Schema, Single-`org_admin` Guard & Staff Management UI (MVP)

1. **Database Schema (`db/src/`) & Reference Seed (`db/seed/010_core_reference.sql`)**
   - **`party/main.sql`:**
     - Add `primary_email`, `billing_email`, `primary_phone`, `emergency_phone_24h`, `website`, `registration_no`, `tax_id`, and `imo_company_number` (with optional 7-digit IMO check-digit validation when non-null) to `party.organization`.
     - Create `party.organization_address` (`id`, `org_id`, `address_type in ('registered', 'operations', 'billing')`, `address_line_1`, `address_line_2`, `city`, `state_province`, `postal_code`, `country_code` FK `core.flag`, `is_primary`, `valid tstzrange`, audit triggers, RLS policies).
   - **`iam/main.sql`:**
     - Add `org_membership_single_admin_ex` GIST exclusion constraint on `iam.org_membership` (`org_id with =, valid with &&` `where (member_role = 'org_admin' and revoked_at is null)`).
     - Add company-scoped contact & maritime fields (`maritime_designation`, `job_title`, `department`, `work_email`, `work_phone`, `emergency_phone_24h`, `office_address_id`, `based_port_code`, `is_primary_contact`, `notify_survey_updates`, `notify_certificate_alerts`, `notify_billing`, `authorization_ref`) to `iam.org_membership` (or 1:1 `iam.org_membership_profile`).
     - Create `iam.user_contact` (`user_id` PK/FK `iam.app_user`, `salutation`, `mobile_phone`, `alternate_phone`, `timezone`, optional mailing address fields, audit triggers, RLS policies).
   - **`db/seed/010_core_reference.sql`:**
     - Register `iam.user_contact` (`RC-1`) and `party.organization_address` (`RC-6`) in `audit_trail.table_retention_policy`.
     - Register `audit_trail.event_type` codes (`party.organization.updated`, `party.organization_address.upserted`, `party.organization_address.removed`, `auth.org_admin.transferred`, `auth.membership.updated`, `auth.user_contact.updated`).

2. **API Surface (`db/src/api/`)**
   - Update `api.organizations` (`20_staff_positions_and_roles.sql`) to include `imo_company_number`, `primary_email`, `primary_phone`, `active_member_count`, `org_admin_user_id`, `org_admin_name`, `org_admin_email`.
   - Add `api.organization_update`, `api.organization_address_upsert`, `api.organization_address_remove`.
   - Add `api.org_members(p_org_id)`, `api.org_member_invite(...)`, `api.org_member_update(...)`, `api.org_member_revoke(...)`, `api.org_admin_transfer(...)`, and `api.my_contact_update(...)`.
   - Update `api.membership_grant` / `api.membership_revoke` (or deprecate in favor of the richer `org_member_*` RPCs while keeping `db/tests/` green).

3. **Verification (`db/tests/`)**
   - pgTAP tests proving:
     - Two overlapping active `org_admin`s on the same `org_id` are rejected by `org_membership_single_admin_ex`.
     - `api.org_admin_transfer` atomically switches `org_admin` without leaving a window with two admins or zero admins (unless explicitly revoking).
     - `int_coordinator` scope enforcement (`assert_in_scope(responsible_office_unit_id)`) blocks cross-station edits.
     - `ext_user` RLS denies reading other companies' addresses, memberships, or `iam.user_contact` PII.
     - `int_viewer` cannot read `iam.user_contact` PII.
   - Regenerate `packages/pgrst-client` types (`rpcs.ts` / views) and run `npm run db:check` + `npm run db:verify`.

4. **Web UI (`apps/web/`)**
   - Add Company Detail route (`/admin/organizations/:id`) linked from [organizations.tsx](../../apps/web/app/actions/admin/pages/organizations.tsx):
     - Company general contact & addresses editor (`Registered`, `Operations`, `Billing`).
     - Designated `org_admin` summary card (warning when unassigned; assign / transfer action).
     - External Users & Maritime Contacts table + "+ Add / Invite User" form.
   - Enhance `/admin/external-users` ([external-users/controller.tsx](../../apps/web/app/actions/admin/external-users/controller.tsx)) to display assigned companies and roles.
   - Extend `/profile` with **My Contact Information** (`api.my_contact_update`).
   - Run `npm run doctor`, `npm run check`, and web integration tests.

---

### Phase 2: Delegated `org_admin` Self-Service Portal

1. **Database & Security (`db/src/private/`, `db/src/api/`)**
   - Add `private.my_admin_org_ids()` in `db/src/private/20_caller_and_scope.sql`.
   - Enable `ext_user` callers holding active `org_admin` for `p_org_id` on:
     - `api.org_member_invite` (restricted to `member_role in ('requester', 'viewer')`)
     - `api.org_member_update` (restricted to non-admin role changes `requester` ↔ `viewer` and contact metadata)
     - `api.org_member_revoke` (forbids self-revocation; touches only `p_org_id`)
     - `api.org_admin_transfer` (atomic handover to an active member of `p_org_id`)
     - `api.organization_update` / `api.organization_address_upsert` / `api.organization_address_remove` (for `p_org_id`)
   - Implement invite-acceptance flow for existing multi-company external users without leaking cross-company profile data prior to acceptance (anti-enumeration).

2. **Web BFF & Portal UI (`apps/web/`)**
   - Enforce `isStepUpValid(auth, context)` on all `org_admin` mutations and handovers in the new `/company/members` controller.
   - Add `"Company Team & Contacts"` navigation entry in [home-page.tsx](../../apps/web/app/actions/home-page.tsx) (`ROLE_NAV.ext_user`) and multi-company `"Acting for"` selector when `my_org_ids().length > 1`.
   - Add adversarial tests verifying:
     - `requester` / `viewer` cannot call `org_admin` endpoints (HTTP 403 / DB `42501`).
     - `org_admin` of Company A cannot view or mutate Company B's users/addresses.
     - `org_admin` cannot suspend a multi-company user globally (`api.user_suspend` stays staff-only).
     - Missing step-up redirects to `/mfa/step-up` (or returns 403 for JSON/problem requests).

---

### Phase 3: Maritime Operational & R9 Integration

1. **Survey Request Contact Integration (`apps/web/` & `db/src/api/42_survey_requests.sql`)**
   - In `/requests/new`, allow selecting company `Port Agent` / `Superintendent` / `DPA` contacts from `api.org_members` to pre-fill `agent_contact` and notification recipients.
   - Enqueue `core.outbox` notifications for `notify_survey_updates` / `notify_certificate_alerts` contacts on survey triage transitions and certificate/deficiency milestones.
2. **Optional Vessel-Scoped External Access (Post-MVP)**
   - If port agents or shipyards require single-vessel isolation rather than company-wide fleet access, add a separate `iam.org_membership_ship_scope(membership_id, ship_id)` filter rather than adding new `member_role` values.
3. **Phase R9 Alignment ([ADR-0028](../adr/0028-canonical-party-and-vessel-identity.md))**
   - Migrate/sync `party.organization.imo_company_number` and `registration_no` with `party.organization_identifier` verification workflows once Gate E sign-off unlocks R9.

---

## 2. Security & Quality Gate Checklist

- [ ] `security-review` label and two human reviewer approvals obtained for [ADR-0036](../adr/0036-company-external-users-and-contacts.md) and Phase 1/2 schema migrations.
- [ ] `npm run db:check` (schema lint + C1–C8 fresh DB checks) passes.
- [ ] `npm run db:verify` (C5 + pgTAP suite including RLS matrix updates) passes.
- [ ] `npm run check` (`typecheck` + `apps/web` unit/DB tests) and `npm run doctor` pass.
