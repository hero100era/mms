# ADR-0039: Survey Job Reporting Workflow, Revision Lifecycle, Atomic Release Posting, and Breakdown-Linked Checklists

- **Status:** Accepted
- **Date:** 2026-12-12
- **Context:** Maritime Management System (MMS) — Survey Job Execution, Reporting, Review, Release & Fleet Register Posting
- **Amends:** ADR-0029 (moves formal review/release lifecycle from `survey.job` to `survey.job_report` for non-`manual_support` jobs; moves breakdown item crediting from approval to release), ADR-0038 (item 7: breakdown crediting now executes inside `private.post_released_report` on release rather than on approval)

## 1. Context & Problem Statement

In classification society operations, the **survey job** (`survey.job`) is the operational assignment (who attends, where, when, and for what scope), whereas the **survey report** is the legally binding record of survey results, checklist evidence, findings, and certificate actions. At `09124d66`, MMS has `survey.job` and result line tables (`survey_line`, `checklist_entry`, `checklist_entry_particular`, `finding_line`, `certificate_line`), but lacks a structured reporting workflow and exhibits several security and integrity gaps:

1. **No revisioned report aggregate:** Only `report_document_id` / `draft_document_id` exist on `survey.job`, with no revision history, amendment reason tracking, content freeze, or release record.
2. **Incomplete & mis-timed register posting:** Approving a job credits `fleet.ship_breakdown_survey_item`, but never updates `fleet.survey_audit`, `fleet.finding_comment`, or `fleet.certificate`—and breakdown crediting runs at *approval* rather than *release*.
3. **No draft-locked content write APIs or smart checklist initialization:** `survey_line`, `checklist_entry(_particular)`, `finding_line`, and `certificate_line` have no write RPCs and no breakdown-aware initialization from `core.checklist_template` / `core.checklist_*`.
4. **Missing countersign and release gates:** `survey.job_review` only supports `approve` / `request_revision` with no trainee/junior countersign step, no `reject` decision, and no separate release step.
5. **Security & RLS defects:**
   - `api.jobs` is granted to `ext_user`, exposing internal `review_notes`, `staged_payload`, `comments`, `fee`, and reviewer identity.
   - `finding_line_ext_read` allows `ext_user` to read non-private draft findings before review/release.
   - Staff RLS on job child tables checks `office_unit_id` only, excluding `handling_unit_id` reviewers who can read `survey.job`.
   - `survey.job_review` lacks an append-only trigger; regulated child FKs use `ON DELETE CASCADE`; `api.job_attendance_add` and `api.job_billing_milestone_add` lack status/edit-lock guards.

## 2. Decisions

### 2.1 Revisioned Report Aggregate (`survey.job_report` & `survey.job_report_event`)
- Introduce `survey.job_report` (UUIDv7, `row_version`, `revision_no >= 1`, `workflow_type_code`, `status`, `supersedes_report_id`, `amendment_reason_code`, `amendment_reason_text`, `prepared_by`, `submitted_at`, `countersign_required`, `countersigned_by/at`, `reviewed_by/at`, `released_by/at`, `content_hash`, `content_snapshot jsonb`, `report_document_id`, `last_attendance_date`).
- Enforce at most **one open revision** (`draft`, `countersign_pending`, `under_review`, `approved`) and at most **one current `released` revision** per job via partial unique indexes.
- Enforce four-eyes SoD via table `CHECK` constraints (`reviewed_by <> prepared_by`, `released_by <> prepared_by`, `countersigned_by <> prepared_by`).
- Append-only `survey.job_report_event` logs every state transition.
- **Storage model (Option A):** Result lines (`survey_line`, `checklist_entry`, `checklist_entry_particular`, `finding_line`, `certificate_line`) remain single live rows per `survey.job`, strictly write-locked (`private.assert_report_editable`) whenever the open `job_report` is not in `draft`. On submit, `content_hash` freezes canonical line content; on release, `content_snapshot jsonb` stores the complete immutable revision snapshot (used for revision diffs, audit, and client portal visibility). On amendment (`revision_no >= 2`), live lines reopen in `draft` and release posting applies only changes relative to the superseded snapshot.
- **`manual_support` compatibility:** `manual_support` jobs retain their existing `staged_payload` approval flow in `api.job_review_submit` and continue using `survey.job.review_*` columns without opening a `survey.job_report`. For workflow-reported jobs, `survey.job.job_status` stays synchronized with revision 1 (`executing` → `pending_review` → `approved` → `completed`), while amendments (`revision_no >= 2`) keep `job_status = 'completed'`.

### 2.2 Fixed State Machine & Data-Driven Workflow Types (`core`)
- Fixed report states: `draft`, `countersign_pending`, `under_review`, `approved`, `released`, `superseded`, `voided`.
- Data-driven `core.report_workflow_type` (`class_periodical`, `statutory`, `occasional_damage`, `audit`, `newbuilding_progress`, `mc_testing`, `pac`) controls `countersign_policy` (`never` | `if_lead_lacks_release` | `always`), `review_policy` (`mandatory` | `optional`), `release_action_code` (`survey.report.release`, `audit_trail.report.release`, `plan.drawing.approve`), `countersign_action_code` (`survey.report.countersign`), `submit_deadline_days`, and `requires_attendance`.
- `core.report_document_requirement` defines conditional clean-document requirements (`doc_type` matching `core.document.doc_type`, optional `vessel_type_mms`, optional `survey_audit_type_code` FK to `core.survey_audit_type`).
- `core.report_amendment_reason` governs amendment and void reason codes (`allows_void`).
- Unreferenced catalog rows (`core.checklist_template`, `core.checklist_*`, `core.report_workflow_type`, `core.report_document_requirement`, `core.report_amendment_reason`) may be safely deleted; referenced or published records are protected.

### 2.3 Breakdown-Linked Smart Checklist Initialization
- Extend `core.checklist_template` with `status` (`draft` / `published` / `retired`) and `workflow_type_code`.
- Extend `core.checklist_item` with optional `breakdown_template_node_id` (FK to `core.breakdown_template_node`) and `required_notation_code` (FK to `core.class_notation` via code or id).
- `api.job_survey_line_initialize` expands a `survey_line`'s published template into `survey.checklist_entry` + `survey.checklist_entry_particular`, filtering notation-gated items against active `fleet.ship_class_notation` and multiplying breakdown-linked items across active `fleet.ship_breakdown_node` instances.

### 2.4 Atomic Release Posting, Onboard Issuance, Amendments & Void
- **OD-1 (Only Designated Reviewer Releases):** Only the designated job reviewer (`survey.job.reviewer_user_id`) may approve and release the report (subject to holding the active `release_action_code` qualification); neither the preparer nor an unrelated staff member may release.
- **OD-2 (Onboard Issuance):** `finding_line.issued_onboard_at` and `certificate_line.issued_onboard_at` record onboard handover timestamps, while all register posting executes atomically in `private.post_released_report` at release (v1).
- **OD-3 (`reject` semantics):** Rejecting a report returns it to `draft` with mandatory notes and records a `rejected` review/event without cancelling the operational job.
- **OD-4 (No Void on Released Reports — Amended per R-21):** Released reports are permanently immutable and cannot be voided (`api.job_report_void` removed). Post-release corrections use formal Amendments (`api.job_report_open_amendment`) for additive/superseding revisions, or forward-only Compensating/Corrective Jobs to withdraw certificates or adjust survey status so the fleet register never drifts out of sync.
- `private.post_released_report` atomically: (1) credits/postpones `fleet.survey_audit`, (2) creates/updates/closes `fleet.finding_comment`, (3) applies `fleet.certificate` actions, (4) executes report-aware idempotent `private.credit_ship_breakdown_items_for_job`, (5) writes `content_snapshot` and supersedes any prior released revision, and (6) emits outbox events.

### 2.5 Security, RLS & Delete-Safety Hardening
- Add `private.can_read_job(p_job_id uuid)` (checking `office_unit_id` or `handling_unit_id` in `private.my_handling_offices()`) and apply it to all job child staff RLS policies.
- Drop `finding_line_ext_read`, revoke `SELECT` on `api.jobs` from `ext_user`, and add `api.client_jobs` and `api.client_job_reports` (released `content_snapshot`, non-private findings only).
- Add append-only trigger to `survey.job_review` and `survey.job_report_event`.
- Change `ON DELETE CASCADE` → `ON DELETE RESTRICT` on regulated job children (`survey_line`, `finding_line`, `certificate_line`, `checklist_entry`, `job_review`, `attendance_record`, `billing_milestone`, `job_parent_fk`).
- Tighten `api.job_attendance_add` (`FOR UPDATE`, open-draft/executing guard, lead/participant check, `private.can_read_job`) and `api.job_billing_milestone_add` (blocked after release unless `int_finance`).
- Generated report PDFs attach to `core.document` with `entity_type = 'job_report'`, `entity_id = job_report.id`, `doc_type = 'survey_report_pdf'` (and `'survey_report_draft_pdf'` for review drafts).

### 2.6 Two-Stage Approval: Stage 1 Onboard Approval Lock & Flexible Stage 2 Release (RO Code / IACS PR17 & PR35)
- **Stage 1 (`onboard_approved`):** `api.job_report_onboard_approve` transitions a `draft` report to `onboard_approved`, computes `onboard_content_hash` + `onboard_snapshot`, and stamps `onboard_locked_at` on all `survey.survey_line`, active `survey.certificate_line`, and public `survey.finding_line` rows (and `issued_onboard_at` where null). Once locked, survey actions, onboard certificates (including deletion and validity/expiry/action changes), public findings, and `before_approval` checklists are immutable, while `after_approval` checklists (`api.job_checklist_post_approval_update`), private notes, supporting documents, and new Full-Term replacement certificate drafts remain open until Stage 2 submission (`api.job_report_submit`).
- **Controlled Certificate Correction (Strict Four-Eyes — Amended per R-19):** The Designated Reviewer never modifies report or certificate lines. If the reviewer finds an issue, they return the report (`request_revision` or `reject`) with mandatory review comments (`last_review_decision`, `last_review_comments`), returning it to `onboard_approved`. Only the lead surveyor / preparer (never the reviewer) may then call `api.job_certificate_line_withdraw_and_replace` (marking the original line `superseded` and inserting a linked replacement line) and resubmit the report for fresh four-eyes review and release.
- **Flexible Stage 2 (Approve and/or Release):** From `under_review`, the Designated Reviewer may either execute one-step **`api.job_report_approve_and_release`** (`under_review` → `released`) or separate **`api.job_report_review('approve')`** (`under_review` → `approved`) followed by **`api.job_report_release`** (`approved` → `released`). Returning a Stage-1-locked report for revision returns it to `onboard_approved` rather than `draft`, preserving Stage-1 onboard immutability.
