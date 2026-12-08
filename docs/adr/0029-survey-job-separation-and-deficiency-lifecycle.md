# ADR-0029: Unified Survey Request Lifecycle, Multi-Stream Jobs, Triage Review & Deficiency Governance

- Status: accepted (approved 2026-12-08)
- Date: 2026-11-08 (revised & unified 2026-12-08)
- Related: [SLICE-01 Domain Spec](../domain/survey-request.md), [ADR-0029 Implementation Plan](../plans/adr-0029-survey-lifecycle-plan.md), ADR-0008 (four-dimension auth), ADR-0009 (scoping patterns), ADR-0013 (pgaudit & reconciliation), ADR-0017 (caller identity in definer functions), ADR-0022 (break-glass forbidden operations), ADR-0024 (idempotency and domain error codes), ADR-0026 (authorization matrix and segregation of duties), ADR-0028 (canonical party and vessel identity), ADR-0030 (maritime qualifications and controlled certificates), ADR-0036 (company external users and contacts)

---

## Context

MMS's `survey` bounded context (`db/src/survey/main.sql`, `db/src/api/42_survey_requests.sql`, `db/src/fleet/main.sql`, `db/seed/020_iam_reference.sql`) currently spans two halves of one continuous lifecycle:

1. **Pre-acceptance commercial intake (`survey.survey_request`, SLICE-01):**
   - `docs/domain/survey-request.md` and `SurveyDetailPage` expect requesters to amend requests (especially in `clarification_requested`) before resubmitting, and maritime port calls routinely incur ETA/ETD slips, local port-agent changes, scope revisions, diversions, or cancellations before triage acceptance. Today, no `api.survey_request_update`, `recall`, or `cancel` RPCs exist, `api.survey_requests` does not expose `row_version` (maintained by `private.stamp()`), and `request_create` still collects `agent_contact` / `additional_emails` without reusing ADR-0036 directory contacts (`api.org_members`).
2. **Post-acceptance & internal operational execution (`survey.job`, Phases R9.2 / R9.4):**
   - `db/src/survey/main.sql` already defines `survey.job` (using `job_status core.task_status_enum`), `survey.job_participant`, `survey.survey_line`, `survey.certificate_line`, `survey.checklist_entry*`, and `survey.finding_line` (paired with `fleet.finding_comment` and `iam.app_user`), yet:
     - `survey.job.job_type` allows only `('survey', 'audit', 'doc')` instead of the classification society's **six operational streams**: `survey`, `audit`, `mc_testing`, `newbuilding`, `pac`, and `manual_support`;
     - `survey.job` carries only `office_unit_id` (no `handling_unit_id` for routed `plan_approval_centre` / `mts_centre` streams);
     - Assigning **both** the Lead Executor (`lead_user_id`) and Designated Reviewer (`reviewer_user_id`) at triage/dispatch is not yet enforced, `job_sod_ck` (`lead_user_id <> reviewer_user_id`) does not block co-attending `survey.job_participant`s from reviewing, and rework loops (`pending_review -> executing`) are unspecified.

This ADR unifies both halves into a single end-to-end Request → Job → Technical Review → Deficiency Closure & Billing design built directly on existing `db/src/` tables.

---

## Decision

### 1. Commercial Intake Lifecycle (`survey.survey_request`): Amend, Recall & Cancel

#### 1.1 Status-Based Mutability Rules
Extend `survey_request_status_ck` in `db/src/survey/main.sql` to permit `'cancelled'` (`'draft'`, `'submitted'`, `'clarification_requested'`, `'accepted'`, `'rejected'`, `'cancelled'`):

| Status | Permitted Actors | Editable Fields | Governance & Transition Rules |
|---|---|---|---|
| `draft` | `ext_user` (`private.my_writable_org_ids()`, i.e. `org_admin` or `requester`; `viewer` denied), in-scope `int_coordinator` / `int_manager` / `int_sysadmin` | `survey_types`, `port_name`, `port_country`, `port_code`, `estimated_arrival`, `estimated_departure`, `scope_description`, `agent_contact`, `additional_emails` (+ explicit `office_unit_id` override for internal staff) | `id`, `request_no`, `request_kind`, `org_id`, and `ship_id` remain immutable after creation. Changing `port_name` or `port_code` without an explicit staff `office_unit_id` re-runs station auto-routing. |
| `clarification_requested` | Same as `draft` | Same fields as `draft` | Requires non-empty `p_reason`. Saving keeps `status = 'clarification_requested'` until resubmitted via `api.survey_request_submit` (UI also offers **Save & Resubmit**). |
| `submitted` | Requester / writable company member (`private.my_writable_org_ids()`); staff use `clarify` / `transfer` | **Logistics-only in-place:** `estimated_arrival`, `estimated_departure`, `agent_contact`, `additional_emails` | **Material fields** (`survey_types`, `port_*`, `scope_description`) cannot be edited in-place while `submitted`; the requester must **Recall** to `draft` (`api.survey_request_recall`) first so coordinators never accept stale scope mid-triage. Logistics updates require `p_reason` and enqueue `survey_request_updated_email`. |
| `accepted` | Locked (immutable intake baseline) | None on `survey.survey_request` | Freezes the four-eyes triaged intake commitment backing spawned `survey.job` rows. Post-acceptance schedule/port/scope execution adjustments happen on `survey.job` / `survey.survey_line` (see §2). |
| `rejected`, `cancelled` | None (terminal) | None | Immutable audit record. UI offers **Duplicate as New Draft**. |

#### 1.2 Recall, Cancellation & Shared Intake Helpers
1. **Recall (`api.survey_request_recall(p_id, p_expected_row_version, p_reason)`):** Transitions `submitted -> draft` with mandatory `p_reason`, emits `survey.request.recalled`, and removes the item from active triage until resubmitted.
2. **Cancel (`api.survey_request_cancel(p_id, p_expected_row_version, p_reason)`):** Transitions `draft | clarification_requested | submitted -> cancelled` with mandatory `p_reason` and emits `survey.request.cancelled`. Direct cancellation on `accepted` requests is blocked once any linked `survey.job` has moved past `'draft'` (pre-dispatch coordinator cancellation, if added, requires `survey.request.triage` + zero active jobs).
3. **Shared PostgreSQL & BFF Helpers:**
   - Extract `private.resolve_survey_request_office(...)` and `private.normalize_additional_emails(text[])` in `db/src/private/40_surveys_and_documents.sql` so `create` and `update` share one routing/validation implementation.
   - Re-verify active `fleet.ship_party` affiliation on `(ship_id, org_id)` when an external user updates/recalls/cancels a `ship` request (`unauthorized_ship_party`, `42501`).
   - Emit `survey.request.updated` with `changed_fields` (and `previous_office_unit_id` / `new_office_unit_id` if re-routed) alongside `private.set_change_context`.
   - Reuse one shared BFF parser/lookup validator (`loadSurveyFormLookups`) and `<SurveyRequestForm mode="create" | "edit" />`, pre-filling `agent_contact` and `additional_emails` optionally from ADR-0036 `api.org_members` contacts (`port_agent`, `technical_superintendent`, `dpa`, `notify_survey_updates = true`) as editable per-voyage snapshots.

---

### 2. Intake-to-Job Bridge & Six Operational Job Streams (`survey.job`)

1. **Request-to-Job Handoff:**
   - On `api.survey_request_accept` (and dispatch), a client `survey_request` spawns **1..N** `survey.job` records (`survey_request_id` FK):
     - `request_kind = 'ship'` spawns `survey.job` rows grouped by `core.survey_audit_catalog.item_kind` (e.g., `'survey'` items into a `survey` job; `'audit'` items such as `SMC`/`ISPS`/`MLC` into an `audit` job).
     - `request_kind = 'doc'` (`ship_id IS NULL`) spawns a `survey.job` with `job_type = 'audit'`, `ship_id IS NULL`, and `org_id = r.org_id` (already permitted by `job_target_ck`).
   - **Direct internal jobs (`survey_request_id IS NULL`):** Internal staff may open `survey.job` records directly without a customer portal request—specifically for **`manual_support`** exceptions and internal/contract-driven **`newbuilding`**, **`mc_testing`**, **`pac`**, or scheduled **`audit`** jobs.
2. **Extend `survey.job` (`db/src/survey/main.sql`):**
   - Keep `survey.job` as the unified job entity (do not introduce a parallel `survey_job` table); keep `core.task_status_enum` states (`draft -> assigned -> executing -> pending_review -> approved -> completed | cancelled | rejected`, with `pending_review -> executing` for reviewer-requested revisions).
   - Expand `job_type_ck` to support all **six operational job streams**:
     `'survey'`, `'audit'`, `'mc_testing'`, `'newbuilding'`, `'pac'`, `'manual_support'` *(mapping `'doc'` catalog items onto `'audit'`, or moving multi-office company audit programmes into the reserved `audit` schema later)*.
   - Support **location-scoped** field jobs (`office_unit_id`, for `survey`, `audit`, `mc_testing`, `newbuilding`, and station-local `manual_support`) and **routed** centre jobs (`nullable handling_unit_id` resolved via `core.routing_rule` / `core.org_unit_coverage` for `pac` and routed `manual_support` centres).
   - Use `parent_job_id` for hierarchical multi-stage/multi-discipline projects (such as `newbuilding` projects decomposing into hull, machinery, outfitting, and trial sub-jobs).

| `job_type` | Target & Scoping Unit | Lead Executor Qualification (`lead_user_id`) | Designated Reviewer (`reviewer_user_id`) Assigned at Triage |
|---|---|---|---|
| **`survey`** *(In-Service Ship Survey)* | `fleet.ship` (`office_unit_id` = attending station) | Qualified `int_surveyor` (`survey` family; ADR-0030 scope/flag qual) | Qualified Senior/Principal `int_surveyor` (Grade ≥ 3 / `survey.report.countersign`) ≠ Lead & `job_participant`s |
| **`audit`** *(Shipboard & Company DOC/ISO Audits)* | `fleet.ship` (`SMC`/`ISSC`/`MLC`) or `party.organization` (`DOC`/`ISO`, `ship_id IS NULL`) (`office_unit_id`) | Qualified `int_auditor` (`audit` family; Lead Auditor qual) | Qualified Senior/Principal `int_auditor` ≠ Lead & audit participants |
| **`mc_testing`** *(Materials, Components & Service Suppliers)* | Manufacturer / works / UR Z17 supplier `org_id` (`ship_id` optional; `office_unit_id` = nearby station) | Qualified Material/Works Surveyor or Engineer | Senior/Principal Material Surveyor or Engineer ≠ Lead & witnessing inspectors |
| **`newbuilding`** *(Newbuilding Construction Survey)* | Shipyard construction `ship_id` (`parent_job_id` project + stage/discipline sub-jobs; `office_unit_id` = site office/station) | Qualified NB Surveyor (`survey` family) | Principal NB Surveyor / Discipline Specialist ≠ Attending Site Team (assign Lead + Reviewer on project and per stage sub-job) |
| **`pac`** *(Plan Approval Centre)* | Drawing / calculation submission (`ship_id` or NB project; `handling_unit_id` → `plan_approval_centre`) | Qualified PAC Engineer (`plan` family / future `int_plan`, `H-16`) | Senior/Principal PAC Engineer (Grade ≥ 3, matching discipline) ≠ Appraising Engineer |
| **`manual_support`** *(MS — Administrative & Document-Backed Support)* | Controlled fleet or finding override (`fleet.ship`, `fleet.finding_comment`, schedules; `office_unit_id` or routed `handling_unit_id`) | **No surveyor/auditor qualification required** (`requires_qualification = false` in `iam.authority_rule`); executed by internal staff (`int_coordinator`, `int_manager`, etc.) with clean supporting documents | **Mandatory independent reviewer** (`reviewer_user_id <> lead_user_id`; `requires_qualification = false` for routine admin/status updates; higher grade / CoC countersign rules for CoC or statutory overrides) |

> **Manual-Support (`manual_support`) Staged Mutation Governance:** Because `manual_support` updates controlled records (such as changing `fleet.ship.status` or issuing/updating/closing/deleting a condition or deficiency in `fleet.finding_comment`) **without** physical attendance or technical qualification checks:
> 1. Transitioning to `pending_review` requires at least one attached `core.document_version` with `scan_status = 'clean'` (e.g., Flag letter, owner declaration, repair evidence) and mandatory `reason`.
> 2. **Staged mutation:** Target table changes are stored on the job payload and **not** applied to `fleet.ship` / `fleet.finding_comment` until the designated `reviewer_user_id` approves, at which point one transaction commits the target change (maintaining `audit_trail.controlled_column` event pairing) and completes the job.
> 3. **Break-glass exclusion (`ADR-0022`):** Break-glass `int_sysadmin` sessions cannot execute or approve `manual_support` business mutations.

---

### 3. Optimistic Concurrency, Triage-Time Dual Assignment & Four-Eyes SoD

1. **Shared `row_version` Optimistic Concurrency Across Requests & Jobs:**
   - Expose `row_version` on `api.survey_requests` (`SurveyRequestRow`) and `api.jobs` / `api.job_detail`.
   - Enforce `p_expected_row_version` + `where id = p_id and status/job_status = ... and row_version = p_expected_row_version` across request transitions (`survey_request_update`, `recall`, `cancel`, and optional triage transitions) and job transitions (`job_assign`, `job_reassign_*`, `job_review_submit`), raising `workflow_conflict` (`40001` → HTTP `409`) on concurrent edits.
2. **Triage-Time Dual Assignment (`api.job_assign`):**
   - Dispatch (`survey.job.assign` or discipline equivalent) binds **both** `lead_user_id` and `reviewer_user_id` up front; a job cannot advance to `executing` or `pending_review` without an assigned `reviewer_user_id`. Mid-flight changes go through audited `api.job_reassign_lead` / `api.job_reassign_reviewer`.
3. **Closed Four-Eyes & Co-Participant SoD:**
   - Preserve `created_by` on `survey.survey_request` (`private.stamp()`), enforcing `created_by <> private.uid()` on triage (`private.survey_request_triage_transition`) and preventing staff from editing `submitted` scope in-place.
   - Retain `survey.job.job_sod_ck` (`lead_user_id <> reviewer_user_id`), and enforce via trigger/function check that **`reviewer_user_id` cannot appear in `survey.job_participant`** for the same `job_id` (nor can an already-assigned reviewer be added as a participant). Where internally initiated, enforce `reviewer_user_id <> survey_request.created_by`.
4. **Qualification & Authority Validation at Assignment AND Sign-Off:**
   - Verify `iam.authority_rule` (min grade, family, unit), `private.assert_not_break_glass`, and `qual.staff_qualification` (when `requires_qualification = true`) for **both** `lead_user_id` and `reviewer_user_id` at `api.job_assign`, and re-verify for `reviewer_user_id` at `api.job_review_submit` (requiring Grade ≥ 3 when reviewing Grade-1 junior leads).
5. **Structured Technical Review & Rework Loop (`survey.job_review`):**
   - `api.job_review_submit(p_job_id, p_expected_row_version, p_decision, p_reason, p_notes)` supports:
     - `'approve'` (`pending_review -> approved` / `completed`): verifies deliverables/clean docs, commits any staged `manual_support` target mutation, records sign-off in `survey.job_review`, and unlocks certificates/reports/billing.
     - `'request_revision'` (`pending_review -> executing`): requires `p_notes`, records the review round in `survey.job_review`, and keeps the same `reviewer_user_id` bound so the original reviewer verifies rework.

---

### 4. Attendance, Findings/Conditions & Milestone Billing

1. **Physical / Remote Attendance (`survey.attendance_record`):**
   - For field streams (`survey`, `audit`, `mc_testing`, `newbuilding`), log attendance sessions (`attended_from`, `attended_to`, `attendance_mode in ('onboard_afloat', 'drydock', 'in_water', 'yard_site', 'factory', 'remote')`, `port_code`, `location_detail`, `boarding_evidence_doc_id`); not required for `pac` or `manual_support`.
2. **Deficiencies, Class Conditions & Finding Comments (`fleet.finding_comment` & `survey.finding_line`):**
   - Extend `fleet.finding_comment` + `survey.finding_line` rather than adding parallel `deficiency` tables:
     - Add structured `regulatory_reference`, `severity` (`detainable`, `major_non_conformity`, `action_required_prior_to_departure`, `rectify_within_14_days`, `rectify_within_30_days`, `next_scheduled_survey`), `raised_by` / `closed_by` referencing `iam.app_user(id)`, and `flag_concurrence_doc_id`.
     - Postponement (`api.finding_comment_postpone`) requires `assert_authority('survey.deficiency.postpone')`, mandatory reason, risk mitigation, and Flag concurrence evidence for statutory items.
     - Closure (`api.finding_comment_close`) requires either (a) attending `closing_job_id` + corrective evidence doc, OR (b) an approved `manual_support` job with clean supporting evidence and independent reviewer sign-off (`reviewer_user_id <> lead_user_id`).
3. **Billing Milestones (`survey.billing_milestone`):**
   - Decoupled fee tracking (`fee_type in ('intake_fee', 'attendance_hourly', 'statutory_certificate_fee', 'plan_appraisal_fee', 'manual_support_fee', 'travel_disbursement')`, `amount`, `currency`, `billed_status in ('unbilled', 'invoiced', 'paid', 'waived')`), reconciling with `survey.job.fee`.

---

## Consequences

- **One unified intake-to-closure contract:** Eliminates boundary drift between request edits/recalls/cancellations (SLICE-01 extension) and multi-stream job execution/review/deficiencies (R9.2/R9.4).
- **Safe agility across all 6 job streams:** `submitted` logistics edits keep triage unblocked without silent scope shifts; `manual_support` empowers non-qualified internal staff via clean supporting evidence, staged mutations, and mandatory independent review; field/PAC streams enforce full qualification + co-participant SoD before dispatch.
- **No duplicate entities:** Builds cleanly on existing `survey.survey_request`, `survey.job`, `survey.job_participant`, `survey.survey_line`, `survey.finding_line`, `fleet.finding_comment`, `core.task_status_enum`, and `core.routing_rule`.
- **Requires `security-review` sign-off (two reviewers):** Touches `survey.survey_request` status constraints, adds `SECURITY DEFINER` RPCs across `survey_request` and `job` workflows, updates `api.survey_requests`, and pairs cleanly with future `int_mts` (`H-15`) and `int_plan` (`H-16`).
