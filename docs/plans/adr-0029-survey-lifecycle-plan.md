# Implementation Plan: Unified Survey Request, Multi-Stream Jobs, Triage Review & Deficiency Governance

- **Governing ADR:** [ADR-0029 (Accepted)](../adr/0029-survey-job-separation-and-deficiency-lifecycle.md)
- **Related ADRs:** [ADR-0022](../adr/0022-break-glass-forbidden-operations.md), [ADR-0024](../adr/0024-idempotency-and-domain-error-codes.md), [ADR-0026](../adr/0026-authorization-matrix-and-segregation-of-duties.md), [ADR-0030](../adr/0030-maritime-qualifications-authorizations-and-controlled-certificates.md), [ADR-0036](../adr/0036-company-external-users-and-contacts.md)
- **Status:** Approved ADR — Ready for Layered Implementation (`security-review` required for DB migrations)
- **Scope:** `db/src/` (`core`, `survey`, `fleet`, `private`, `api`), `db/seed/`, `db/migrations/`, `db/tests/`, `packages/pgrst-client/`, `apps/web/`

---

## 1. Phase Breakdown (Layered Growth)

### Phase 1: Survey Request Amendment, Recall, Cancellation & ADR-0036 Contact Prefill

1. **Database Schema & Shared Private Helpers (`db/src/` & `db/seed/010_core_reference.sql`)**
   - **`db/src/survey/main.sql`:** Extend `survey_request_status_ck` to allow `'cancelled'`.
   - **`db/src/private/40_surveys_and_documents.sql`:** Extract `private.resolve_survey_request_office(...)` and `private.normalize_additional_emails(text[])` from `api.survey_request_create` so create and update share one routing/validation path.
   - **`db/src/api/42_survey_requests.sql`:**
     - Expose `r.row_version` on `api.survey_requests`.
     - Add `api.survey_request_update(...)`: enforces `FOR UPDATE`, `row_version = p_expected_row_version` (`workflow_conflict` / `40001`), `private.my_writable_org_ids()` + active `fleet.ship_party` re-check for `ship` requests, state-gated field rules (`draft` / `clarification_requested` full mutable fields with immutable `ship_id`/`org_id`/`request_kind`; `submitted` logistics-only ETA/ETD/agent/emails), station re-routing on port change in `draft`/`clarification_requested`, `private.set_change_context`, `survey.request.updated` event, and `survey_request_updated_email` outbox enqueueing when `submitted`.
     - Add `api.survey_request_recall(p_id, p_expected_row_version, p_reason)` (`submitted -> draft`) and `api.survey_request_cancel(p_id, p_expected_row_version, p_reason)` (`draft | clarification_requested | submitted -> cancelled`).
   - **`db/seed/010_core_reference.sql`:** Register `survey.request.updated`, `survey.request.recalled`, and `survey.request.cancelled` in `audit_trail.event_type`.
   - Generate reviewed migration via `npm run db:plan`.

2. **Client Types, Worker & Web UI (`packages/pgrst-client/`, `apps/web/`)**
   - Add `row_version` to `SurveyRequestRow` (`views.ts`) and `survey_request_update` / `recall` / `cancel` to `rpcs.ts`.
   - Add `survey_request_updated_email` handler in [poller.ts](../../apps/web/app/jobs/poller.ts).
   - Add `edit: get('/requests/:id/edit')` and `update: post('/requests/:id/edit')`, `recall: post('/requests/:id/recall')`, and `cancel: post('/requests/:id/cancel')` in [routes.ts](../../apps/web/app/routes.ts).
   - Extract shared `parseAndValidateSurveyRequestForm(...)` from [requests/controller.tsx](../../apps/web/app/actions/requests/controller.tsx) and refactor [form.tsx](../../apps/web/app/actions/requests/pages/form.tsx) into shared `<SurveyRequestForm mode="create" | "edit" />` with:
     - Read-only `request_kind` / `org_id` / `ship_id` on edit, hidden `row_version`, **Save Changes** vs **Save & Submit / Resubmit**, and optional one-click contact prefill from ADR-0036 `api.org_members`.
     - Restricted logistics-only edit + **Recall to Draft** / **Cancel Request** on `submitted`, and **Duplicate as New Draft** on `rejected` / `cancelled`.

3. **Phase 1 Tests:** pgTAP tests for update/recall/cancel auth, `ship_party` re-check, `40001` conflict, and audit events; web tests in `survey.test.ts`, `poller.test.ts`, and `r6-sod.test.ts`.

---

### Phase 2: Multi-Stream `survey.job` Extension, Attachment Plumbing & Triage-Time Dual Assignment

1. **Schema & Reference Seeds (`db/src/` & `db/seed/`)**
   - **`db/src/core/main.sql` & `db/seed/010_core_reference.sql`:**
     - Seed `'audit'` items in `core.survey_audit_catalog` (`SMC-*`, `ISPS-*`, `MLC-*`) alongside existing `'survey'` and `'doc'` items.
     - Add `'revision_requested'` / review cycle metadata on `survey.job` (`handling_unit_id uuid references core.org_unit(id)`, `job_type_ck` expanded to `'survey', 'audit', 'mc_testing', 'newbuilding', 'pac', 'manual_support'`, `review_status`, `reviewed_by`, `reviewed_at`, `review_notes`, `staged_payload jsonb`).
     - Create `survey.job_review` (append-only review round log) and a trigger enforcing that `reviewer_user_id` cannot appear in `survey.job_participant` for the same `job_id`.
   - **`db/seed/010_core_reference.sql` & `020_iam_reference.sql`:**
     - Register `survey.job.created`, `survey.job.assigned`, `survey.job.reviewer_reassigned`, `survey.job.review_approved`, `survey.job.revision_requested`, `survey.job.completed`, `survey.job.cancelled` in `audit_trail.event_type` and authority rules (`survey.job.assign`, `survey.job.review`, `manual_support.execute`, `manual_support.approve`, `survey.deficiency.postpone`).
   - **Document/Upload Support (`db/src/private/40_surveys_and_documents.sql`, `70_uploads_and_quarantine.sql`, `db/src/api/43_documents_and_uploads.sql`):**
     - Extend `entity_type` checks and `private.can_read_document` to support `'survey_job'` attachments scoped to the job's `office_unit_id` / `handling_unit_id`.

2. **Triage Dispatch & Dual Assignment APIs (`db/src/api/44_survey_jobs.sql`, `42_survey_requests.sql`)**
   - Expose `api.jobs` view and `api.job_detail(p_job_id)` RPC (including `row_version`, `lead_user_id`, `reviewer_user_id`, `participants`, `survey_lines`, `finding_lines`, `reviews`, `documents`).
   - Update triage/dispatch flow: `api.survey_request_accept` + `api.job_create_from_request` splits `'ship'` requests by `core.survey_audit_catalog.item_kind` (`'survey'` / `'audit'`) and `'doc'` requests into `'audit'` jobs (`ship_id IS NULL, org_id`), and `api.job_create` supports direct internal jobs (`survey_request_id IS NULL`).
   - Implement `api.job_assign(p_job_id, p_expected_row_version, p_lead_user_id, p_reviewer_user_id, p_participant_ids, p_reason)`:
     - Validates both `lead_user_id` and `reviewer_user_id` (`lead <> reviewer`, neither overlaps `participants`, `created_by <> reviewer_user_id` when internally requested, active position/authority rule + qualification when `requires_qualification = true`, Grade ≥ 3 reviewer for Grade-1 junior leads, `assert_not_break_glass`).
   - Implement `api.job_reassign_lead`, `api.job_reassign_reviewer`, and `api.job_review_submit(p_job_id, p_expected_row_version, p_decision, p_reason, p_notes)` (`'approve'` vs `'request_revision'`, re-verifying `reviewer_user_id` qualification/authority at sign-off).

3. **Triage & Job Dispatch Web UI (`apps/web/` & `packages/pgrst-client/`)**
   - Add `/jobs` queue, `/jobs/:id` detail/execution/review page, and dual Lead + Reviewer selector panel on `/triage/:id` dispatch (filtered by discipline family, qualification, and SoD exclusion).

---

### Phase 3: Manual-Support (`manual_support` / MS) Staged Exception Workflow

1. **Controlled Operations & Status Support (`db/seed/010_core_reference.sql`, `db/src/api/`)**
   - Add closure/rectified codes to `core.finding_status` (e.g., `'C'` Closed, `'X'` Deleted/Voided) and define allowed `manual_support` action kinds:
     - `ship_status_change` (`fleet.ship.status`)
     - `finding_issue` / `finding_update` / `finding_close` / `finding_delete` (`fleet.finding_comment`)
   - Enforce clean supporting document (`core.document_version.scan_status = 'clean'`) on `'survey_job'` before moving `manual_support` to `pending_review`.
   - Enforce `requires_qualification = false` for `manual_support` lead execution while requiring grade/SoD authority on `reviewer_user_id` (higher grade/authority for CoC or statutory overrides; `assert_not_break_glass` enforced).
   - Execute target mutation (`fleet.ship` / `fleet.finding_comment`) **inside** `api.job_review_submit(..., 'approve')` only upon independent reviewer approval, calling `private.set_change_context` so `audit_trail.controlled_column` reconciliation stays 100% consistent.

2. **Web UI & Adversarial Tests**
   - Build internal `/jobs/new?job_type=manual_support` form (target ship/finding, operation selector, staged payload fields, clean document attachment upload) and reviewer comparison diff card on `/jobs/:id`.
   - Test that unapproved or document-less `manual_support` jobs cannot mutate `fleet.ship.status` or `fleet.finding_comment`, and that break-glass `int_sysadmin` and self-review are rejected (`42501`).

---

### Phase 4: Field Attendance, Deficiency Postponement/Closure & Billing Milestones

1. **Tables & APIs (`db/src/survey/main.sql`, `db/src/fleet/main.sql`, `db/src/api/`)**
   - Add `survey.attendance_record` and `survey.billing_milestone` tables (`generated always as identity` / `uuidv7` per ADR-0034).
   - Add structured `regulatory_reference`, `severity`, `raised_by` / `closed_by` (`iam.app_user`), and `flag_concurrence_doc_id` on `fleet.finding_comment` / `survey.finding_line`.
   - Implement `api.finding_comment_postpone` (requires `survey.deficiency.postpone` + Flag concurrence doc for statutory items) and `api.finding_comment_close` (requires either attending closing survey/audit job or approved `manual_support` job).
   - Add `survey.survey_request` pre-dispatch guard in `api.survey_request_cancel` blocking cancellation if linked `survey.job`s have moved past `draft`.

---

### Phase 5: Specialized Streams (`pac`, `newbuilding`, `mc_testing`) & Engineering Roles

1. **Engineering Capability Roles (`H-15` / `H-16` alignment) & Routing**
   - Wire `int_mts` / `int_plan` capability roles (or rule-gated `engineers`) with `core.routing_rule` (`handling_unit_id`) for `pac` and routed `manual_support` centres.
   - Implement `newbuilding` hierarchical `parent_job_id` project -> stage sub-job dispatch, and `mc_testing` manufacturer-scoped (`org_id`, optional `ship_id`) job creation and material certificate lines.

---

## 2. Security & Quality Gate Checklist

- [x] [ADR-0029](../adr/0029-survey-job-separation-and-deficiency-lifecycle.md) reviewed and approved (`Status: accepted`).
- [ ] `security-review` label and two human reviewer approvals obtained for each DB migration (`db/migrations/`).
- [ ] `npm run db:check` (schema lint + C1–C8 fresh DB checks) and `npm run db:verify` (C5 + pgTAP RLS/SoD suite) pass per phase.
- [ ] `npm run check` (`typecheck`, `npm test`, `check:boundary`) and `npm run doctor` pass per phase.
