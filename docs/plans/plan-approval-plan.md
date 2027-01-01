# Implementation Plan — Plan Approval Management (PA) — Verified Revision 4

| Item | Value |
| :--- | :--- |
| Repository | `hero100era/mms` |
| Baseline Commit | `da5a952a5aa896bfef5474ad8ffe969476fbaa73` (`main`) |
| Governing ADR | [ADR-0046](../adr/0046-plan-approval-management.md) (`Accepted`) |
| Compatibility Policy | **None** (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). Obsolete compatibility shims are removed cleanly in PA-1; dev/test DBs are reset via `npm run db:reset -- --force`. |

## 0. Verification Audit of `implementation_plan_v3.md` Against `da5a952`

Before execution, every item in `implementation_plan_v3.md` was audited directly against `da5a952`. The core architecture (D-1 through D-15, `pa` schema, matrix-only qualification, optional IMO + yard identity, no silent defaults, PR 29 contracts, four-eyes letters, TOCA gate, survey-attention handover) and all 12 compatibility removals (C1–C12) are **valid and accepted**, with **9 verified corrections/additions** applied below:

| # | Area | Finding in `da5a952` | Adjustment Applied |
| :--- | :--- | :--- | :--- |
| **A1** | PA-0 gate | `v3` paused at PA-0 awaiting ADR-0046 acceptance; product owner already ratified §15 decisions and requested full end-to-end execution. | ADR-0046 created as `Accepted`; execute PA-0 → PA-10 continuously. |
| **A2** | PA-1 C2 (`MTS_REV`) | `v3` missed 3 `MTS_REV` inserts: `db/fixtures/testenv-fixtures.sql:570-585`, `db/tests/toca_cof_mandatory_certificates.sql:84`, and `db/tests/admission_direct_job_linking.sql:75,77` (all already hold `GEN/FIS_ANNUAL 'L'`). | Delete all 3 missed `MTS_REV` inserts alongside `PLAN_APP`. |
| **A3** | PA-1 C4 (`OTHER`/`CHE`/`MIL`) | `v3` missed `db/seed/025_qual_reference.sql:802-804` cleanup `delete ... where row_code in ('CHE', 'OTHER', 'MIL')`. | Remove cleanup delete in `025_qual_reference.sql` alongside C4. |
| **A4** | PA-1 C9 (`required_notation_id`) | `v3` missed 3 positional calls to `api.checklist_item_upsert(...)` in `db/tests/two_stage_checklist_workflow.sql:138,140,142`. | Update those 3 positional calls when removing `p_required_notation_id`. |
| **A5** | PA-1 C10 (`poller.ts`) | `v3` cited only 2 handlers (`survey_request_submitted_email`, `qual_expiry_reminder`), missing `survey_request_updated_email` (`poller.ts:91-108`). | Clean all 3 handlers to strict single-recipient payloads. |
| **A6** | PA-1 C12 (`flag-delegations`) | `admin/flag-delegations/controller.tsx:72` redirects both `case-auth` and `external-certs` to `/flag-operations`. | Remove both legacy tab redirects cleanly. |
| **A7** | Authority rules (`checkOrgDocs`) | `npm run db:check` enforces exact parity between `iam.role_authority_rule` and `docs/org/default-role-rules.md`. `v3` only updated the doc in PA-7. | Update `docs/org/default-role-rules.md` in every card that changes authority rules (PA-2, PA-3, PA-7, PA-9). |
| **A8** | PA-3 schema lists | `v3` §10.7 missed two hardcoded schema lists: `db/scripts/check.ts:60` (A-01 audit lint) and `db/tests/bootstrap.sql:137,243` (schema count `11` → `12`). | Update `db/scripts/check.ts` and `db/tests/bootstrap.sql` in PA-3. |
| **A9** | Migration lock & REVIEW.md | `npm run db:check` runs `check-migrations.ts` (`runReleaseGateCheck({ checkCandidateReviews: true })`), requiring complete `REVIEW.md` and `npm run db:lock` for generated migrations. | After each DB card's `db:plan`, complete `REVIEW.md` and run `npm run db:lock`. |

---

## 1. Execution Sequence (PA-0 → PA-10)

### PA-0 — ADR-0046 & Documentation
- Create `docs/adr/0046-plan-approval-management.md` (`Accepted`), `docs/domain/plan-approval.md`, `docs/plans/plan-approval-plan.md`, and link in `docs/README.md`.

### PA-1 — Remove Backward-Compatibility Code (C1–C12 + A2–A6)
1. **C1**: `private.normalize_cert_matrix_operation` (`private/48_flag_delegation.sql`) — accept only canonical `full_term`, `short_term`, `conditional`, `endorse`, `extend`, `exemption`; unknown raises `invalid_operation_code` (`22023`).
2. **C2/C3 (+A2)**: Delete inactive `PLAN_APP`, `MTS_REV` from `010_core_reference.sql`, `025_qual_reference.sql`, `testenv-fixtures.sql`, `toca_cof_mandatory_certificates.sql`, `admission_direct_job_linking.sql`; remove legacy pattern branches from `private/40_surveys_and_documents.sql`, `api/44_survey_jobs.sql`, `api/60a_proposals_and_qualifications.sql`, `api/60c_training_plans_and_remedial.sql`.
3. **C4 (+A3)**: Delete inactive vessel groups `OTHER`, `CHE`, `MIL` from `010_core_reference.sql` and stale cleanup delete from `025_qual_reference.sql:802-804`.
4. **C5–C8**: Remove dead seed cleanup blocks in `010_core_reference.sql:703-730,911-915`, `012_class_notations.sql:495-515`, `025_qual_reference.sql:688-691`.
5. **C9 (+A4)**: Drop `core.checklist_item.required_notation_id`, FK/index, gate in `private/47c_job_reports_checklists_and_sod.sql`, RPC param/fields in `api/47d_job_reports_templates_and_cms.sql`, web editor/controller/types, and update `db/tests/two_stage_checklist_workflow.sql`.
6. **C10 (+A5)**: Remove `additional_emails[]`/`recipients[]` fallbacks in all 3 handlers of `apps/web/app/jobs/poller.ts` (missing `recipient` throws fatal error → dead-letter); update `poller.test.ts`.
7. **C11**: Delete `/admin/report-templates` legacy route (`routes.ts`, `admin/checklist-templates/controller.tsx`) and update tests.
8. **C12 (+A6)**: Delete `?tab=case-auth` and `?tab=external-certs` redirect branch in `admin/flag-delegations/controller.tsx`; update `flag-delegations.test.ts`.
9. Run `db:plan`, complete `REVIEW.md`, `db:lock`, `db:check`, `db:test`, `check:types-fresh`, `typecheck`, web tests.

### PA-2 — Vessel Identity, Optional IMO, No Silent Defaults, Yard Identity, `OFFSHORE`
1. `fleet.ship` (`db/src/fleet/main.sql`): drop NOT NULL on `imo_number` & `flag_code`, drop defaults on `flag_code`, `type_iacs`, `type_mms`, add `builder_org_id`, `yard_hull_no`, `imo_exemption_code`, `imo_exemption_note`, CHECKs (`private.is_valid_imo_number`, flag/IMO/exemption/yard rules), `ship_yard_identity_uk`, trigger `fleet.ship_identity_guard()`.
2. Helpers: `private.ship_identity_label(uuid)` (SQL) and `apps/web/app/lib/format/vessel.ts` `formatVesselIdentity()` (TS).
3. Flag resolvers (`private/48_flag_delegation.sql`): return `flag_not_declared` when `v_ship.flag_code is null` (no ledger row written).
4. RPCs (`api/40_fleet_and_ships.sql`): update `api.ships`, `api.ship_detail`, `api.ship_create` (remove `'PA'`/`'BC'`/`'OC'` defaults, support yard identity & exemption, require `fleet.ship.newbuilding.register` when `status = 'under_construction'`), add `api.ship_assign_imo`, `api.ship_set_imo_exemption`, enforce status transition guards in `api.ship_update_particulars`.
5. Seeds & docs: add `OFFSHORE` column + N/A cell rules (`PA_2I`, `PA_2K`, `PA_2L` × `OFFSHORE`) in `010_core_reference.sql`; add `fleet.ship.newbuilding.register` in `020_iam_reference.sql` + `docs/org/default-role-rules.md`; seed new audit event types.
6. Regenerate invalid 7-digit IMO literals across fixtures and tests using valid check digits.
7. Update web ships module (register page without PA/BC/OC preselection, yard identity, exemption, IMO assignment/exemption actions), `pgrst-client` types, and add `db/tests/vessel_identity.sql` + web tests.

### PA-3 — Schema `pa`; Projects, Parties, PR 29 Contracts, Vessels
1. Add `pa` to `db/schemas.txt`, `db/bootstrap/02_schemas.sql`, `db/bootstrap/03_privileges.sql`, `db/scripts/check.ts` (A8), `db/tests/bootstrap.sql` (A8), `db/tests/privileges.sql`.
2. Create `db/src/pa/main.sql` with `pa.ship_scope_map`, `pa.project_no_seq`, `pa.project`, `pa.project_party`, `pa.construction_contract`, `pa.project_vessel`, RLS policies, `private.stamp()`, `private.audit_capture()`, retention rows (`RC-3`).
3. Create `db/src/private/80_plan_approval.sql` (`pa_can_read_project`, `qual_has_matrix_cell`, `pa_scope_col`, `pa_assert_qualified_for_revision`).
4. Create `db/src/api/53_plan_approval_projects.sql` (`api.pa_projects`, `api.pa_project_parties`, `api.pa_construction_contracts`, `api.pa_project_vessels`, `api.pa_project_create/update/set_status`, `api.pa_project_party_set/remove`, `api.pa_contract_create/update`, `api.pa_project_vessel_add/update/deactivate`).
5. Seed `pa.ship_scope_map`, `pa.project.manage` authority rule (+ `docs/org/default-role-rules.md`), break-glass forbidden entry, and event types.
6. Add `/plan-approval` routes, controller, and project pages (list with pagination, create, detail with overview/parties/contracts/vessels). Add `db/tests/plan_approval_projects.sql` + `rls_matrix.csv` entries.

### PA-4 — PAC Jobs Inside Projects; Matrix Eligibility
1. Add `pa.project_job` (`job_id` PK → `survey.job`, `project_id`, `discipline_row_code`) + trigger validating `job_type = 'pac'` and `section = 'plan_approval'`.
2. Refactor `api.job_create`: reject `'pac'` with `pac_job_requires_project`; extract `private.job_create_core(...)`.
3. Add `api.pa_project_job_create`, `api.pa_project_jobs`, `api.staff_pa_qualifications`.
4. Update `private.assert_job_assignee_eligible` (`pac` branch) and `api.job_assignable_staff` (`has_discipline_qual` replacing `has_plan_approve`) to enforce exact `(discipline_row, ship_scope_col)` matrix cell at `Q`/`L` (trainee `T` participant-only).
5. Remove `'pac'` from `/jobs/new`; link PAC job creation from project detail. Add `db/tests/plan_approval_jobs.sql`.

### PA-5 — Document Register, Submissions, Revisions, Uploads (U1–U9)
1. Add `pa.document`, `pa.submission`, `pa.document_revision`, `pa.revision_vessel` with triggers, RLS, audit, retention.
2. Wire all 9 upload/document hooks U1–U9 (`core/main.sql`, `private/70_uploads_and_quarantine.sql`, `private/40_surveys_and_documents.sql`, `api/43_documents_and_uploads.sql`, `apps/web/app/actions/uploads/shared.ts`) for `pa_document` and `pa_letter` (worker-only).
3. Add `api.pa_documents`, `api.pa_document_revisions`, `api.pa_submissions`, `api.pa_document_register/update/cancel`, `api.pa_submission_create/submit/acknowledge`, `api.pa_revision_attach/detach/set_vessels/withdraw`.
4. Add web document register, submission, and revision upload UI; add `db/tests/plan_approval_documents.sql` and upload tests.

### PA-6 — Technical Review Cycle
1. Add `pa.comment`, `pa.comment_response` (append-only), `pa.consultation` with RLS (external users see only `visibility = 'external'` AND `released_in_letter_id is not null`).
2. Add `api.pa_comments`, `api.pa_comment_responses`, `api.pa_consultations`, `api.pa_comment_save/withdraw/close/respond`, `api.pa_consultation_request/respond`.
3. Add web review tabs (comments, responses, consultations); add `db/tests/plan_approval_review.sql`.

### PA-7 — Plan Approval Letters; Retire PAC Job-Report Workflow & `plan.drawing.approve`
1. Add `pa.letter_no_seq`, `pa.letter`, `pa.letter_item`, `pa.item_vessel` with draft-only edit triggers and issued-letter immutability trigger (allowing only worker `rendered_document_id` update from null).
2. Add `api.pa_letters`, `api.pa_letter_items`, `api.pa_document_vessel_status` (including derived `flag_changed`), `api.pa_letter_create/item_set/item_remove/submit_for_check/return/issue/cancel`, and `private.pa_letter_render_complete`.
3. Implement full 12-step gate order in `api.pa_letter_issue` (four-eyes, preparer + signatory matrix re-check across all vessels, `resolve_plan_authorization` with signatory personnel + ledger insert, rule-basis snapshot, comment release, outbox `pa_letter_render` + per-recipient `pa_letter_issued_email`).
4. Retire PAC job-report workflow (`api.job_start`, `private/47a`, `api/47c`, `report_workflow_type_job_type_ck`, seed rows `010:1195,1225`, `api.job_submit_for_review` `pac_job_incomplete` gate, `streams.ts` `hasReportWorkflow: false`) and delete `plan.drawing.approve` everywhere (`private/40`, `020_iam_reference.sql`, `api/60a`, `api/60c`, `triage-detail.tsx`, `docs/org/default-role-rules.md`, `docs/adr/0039`).
5. Register `api.pa_letter_issue` in `audit_trail.regulated_function` and update `db/tests/completeness.sql` (16 → 17).
6. Add worker RML PDF renderer (`pa-letter-renderer.ts` + `pa_letter_render` / `pa_letter_issued_email` / `pa_submission_acknowledged_email` handlers in `poller.ts`) and web letter pages. Add `db/tests/plan_approval_letters.sql` + `pa-letter-renderer.test.ts`.

### PA-8 — External Applicant Experience
1. External portal navigation, project/document/submission/comment-response/issued-letter pages, isolation verification (no draft/internal comments, no unissued letters, foreign org denied).

### PA-9 — Integrations: TOCA, Survey Attention, Ship Technical Record
1. Add `pa.survey_attention_verification` (append-only), `private.pa_project_appraisal_complete(uuid)`, `api.pa_survey_attention`, `api.pa_survey_attention_verify`, `api.pa_ship_approved_documents`.
2. Enforce `plan_appraisal → satisfied` gate in `api.class_admission_update_requirement` (`plan_appraisal_requires_issued_letters`) and auto-transition to `in_progress` on `pa_project_create('class_admission')`.
3. Seed `pa.survey_attention.verify` (+ `docs/org/default-role-rules.md`).
4. Add Ship "Approved Plans" tab, NB job survey-attention panel, and TOCA links. Add tests.

### PA-10 — Hardening, Docs & Final Verification
1. Update `docs/security/authorization-matrix.md`, `docs/testing/authorization-acceptance-matrix.md`, `docs/compliance/evidence-requirements.md`, `docs/plans/README.md`, `docs/review/controller-http-contract-inventory.md`.
2. Run full verification: `db:check`, `db:test`, `db:verify`, `check:types-fresh`, `typecheck`, `npm test`, `check:boundary`, `doctor`.
3. Produce final `.patch` file cleanly against `da5a952`.
