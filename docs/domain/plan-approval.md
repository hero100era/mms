# Plan Approval Management Domain Specification

This document defines the business model, lifecycle, authorization, and integration rules for **Plan Approval (Design Appraisal)** in MMS, governed by [ADR-0046](../adr/0046-plan-approval-management.md).

## 1. Domain Model

Plan approval operates at two levels:

- **Project / Design Level (`pa.project`)**: Represents a newbuilding series, major alteration, or Transfer of Class (TOCA) appraisal managed by a Plan Approval Centre (`plan_approval_centre`). Holds project parties (`applicant`, `builder`, `designer`, `owner`), IACS PR 29 construction contracts (`pa.construction_contract`), project disciplines (`pa.project_discipline` + `pa.project_discipline_member`), drawing register (`pa.document`), transmittals (`pa.submission`), revisions (`pa.document_revision`), review comments/responses (`pa.comment`, `pa.comment_response`), and inter-discipline consultations (`pa.consultation`).
- **Vessel / Decision Level (`pa.project_vessel`, `pa.revision_vessel`, `pa.item_vessel`)**: Every vessel is a `fleet.ship` row (newbuildings have `status = 'under_construction'`, optional `imo_number` and `flag_code`, and immutable `builder_org_id` + `yard_hull_no`). Each `pa.letter_item` records per-vessel applicability, statutory flag authorization evaluation (`flag_evaluation_id`), and a JSONB `rule_basis_snapshot`.

## 2. Ship-Type Scope Mapping (`pa.ship_scope_map`)

| `fleet.ship.type_mms` | `qual.matrix_column` (`section = 'plan_approval'`) |
| :--- | :--- |
| `BC`, `OT` | `BULK_OIL` |
| `CT`, `GC` | `CHEM_GAS` |
| `PS`, `PH` | `PASSENGER` |
| `YT` | `YACHT` |
| `OC`, `PR`, `CH` | `CONVENTIONAL` |
| `MO` | `OFFSHORE` |

## 3. Core Workflows

1. **Project & PR 29 Contract Setup**: PAC coordinator/manager registers a project, parties (≥ 1 `applicant`), PR 29 contracts (`original`, `amendment_additional_vessels`, `type_change`), and links vessels (validating option exercise ≤ 1 year from contract signing, matching `fleet.ship.contract_date`, and consistent series `rules_edition`).
2. **Project Disciplines & Assignment**: Each discipline (`PA_2A`–`PA_2L`, `PA_CYBER`) is created directly under the project (`pa.project_discipline`, status `open`/`closed`). Lead and Reviewer (`lead_user_id <> reviewer_user_id`) are assigned via `api.pa_project_discipline_assign` and must hold active `Q` or `L` qualification in `(discipline_row, ship_scope_col)` for at least one active project vessel with no overdue/unsatisfactory monitoring. Trainees (`T`) may join only via `pa.project_discipline_member` (`trainee`/`participant`).
3. **Document Register & Submissions**: Internal staff or external `applicant`/`designer` users register drawings (`pa.document`), create transmittals (`pa.submission`), upload PDFs/drawings through quarantine (`entity_type = 'pa_document'`, `doc_type = 'drawings'`), and attach clean revisions (`pa.document_revision`) scoped to all or selected project vessels.
4. **Technical Review**: Participants (including trainees) raise draft comments (`design`, `survey_attention`, `information`) and optional inter-discipline consultations (`pa.consultation`). Draft comments remain invisible to external parties until released by an issued letter.
5. **Four-Eyes Plan Approval Letters (`pa.letter`)**: A qualified preparer (`pa.letter.prepare`) drafts a letter with per-revision dispositions (`approved`, `approved_with_comments`, `resubmit`, `noted`, `recommended`, `withdrawn`) and submits it for check. A qualified, independent discipline reviewer (`pa.letter.issue`, ≠ preparer, not a participant/trainee member) issues the letter (`api.pa_letter_issue`), which verifies matrix qualification for both preparer and signatory across every vessel on every item, checks Flag Administration authorization (passing signatory as personnel) and records ledger rows for statutory items, freezes rule-basis snapshots, releases draft comments, numbers the letter (`PAL-YYYY-NNNNNN`), emits `pa.letter.issued`, and enqueues PDF rendering (`pa_letter_render`) and recipient notifications (`pa_letter_issued_email`).
6. **Handover & Integrations**:
   - **Survey Attention**: Released `survey_attention` comments appear on attending survey jobs via `api.pa_survey_attention` and are verified via `pa.survey_attention_verification`.
   - **TOCA Gate**: Satisfying a `plan_appraisal` class admission requirement requires a linked PA project where `private.pa_project_appraisal_complete` holds.
   - **Ship Technical Record**: `api.pa_ship_approved_documents` surfaces current effective approved plans per vessel, flagging `flag_changed` when a ship's flag changes after statutory approval.
