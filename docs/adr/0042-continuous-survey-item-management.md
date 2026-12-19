# ADR-0042: Continuous Survey Item (CSM / CSH / Periodic) Management

## Status
Accepted (2026-12-19)

## Context
Previously, `/surveys/:id?section=continuous_survey` displayed a read-only table of `fleet.ship_breakdown_survey_item` rows, and crediting occurred only implicitly via checklist entries touching the same breakdown node. That model lacked explicit job-level scoping, Chief Engineer confirmatory survey tracking, postponement governance, and ESP/CHS regulatory guardrails.

## Decision
Introduce a report-scoped staging workflow for Continuous Survey Items aligned with IACS UR Z7, UR Z10, UR Z18, and UR Z20:

1. **Master Register Extensions (`fleet.ship_breakdown_survey_item`)**
   - `ce_eligible boolean` — flags machinery items eligible for Chief Engineer examination + surveyor confirmatory survey.
   - `postponement_count integer` — tracks consecutive postponements since last credit to enforce the single-postponement limit.
   - `last_credit_method varchar(30)` — records how the item was last credited (`surveyor_open_up`, `surveyor_external_running`, `ce_confirmatory`, `pms_audit`, `checklist_auto`).
   - Added `'survey_item_credited'` and `'survey_item_postponed'` event types to `fleet.ship_breakdown_event`.

2. **Job-Scoped Staging Table (`survey.job_continuous_survey_item`)**
   - Follows the `draft -> review -> release` immutability lifecycle of `survey.job_report`.
   - Captures `action` (`credit`, `postpone`, `defer_with_coc`, `not_examined`), `credit_method`, `examination_date`, `ce_overhaul_date`, `postpone_to`, `postponement_reason`, `linked_finding_line_id`, `evidence_document_id`, `remarks`, and `posted_report_id`.
   - Included in `private.report_build_snapshot` for immutable release snapshots.

3. **Regulatory Guardrails Enforced in PostgreSQL**
   - **ESP / CHS Exclusion (IACS UR Z7 / Z10)**: Blocks crediting or postponing `CHS` items on vessels holding an active `ESP` class notation.
   - **CE Confirmatory Survey Rules**: Requires `ce_eligible` (or `CMS` + `equipment_type.cms_eligible`), a `ce_overhaul_date` within 90 days of the confirmatory examination date, and an attached CE overhaul report document (enforced by Gate 7n completeness check); anchors `last_credited_date` to `ce_overhaul_date`.
   - **PMS Audit Credit (IACS UR Z20)**: Requires an active `PMS` class notation on the vessel.
   - **Postponement Governance**: Caps postponements at 3 months past `next_due_date`, requires a justification, and allows at most one postponement since the last credit.
   - **Defer with Condition of Class**: Gate 7n requires `linked_finding_line_id` before report submission.

4. **Atomic Commit on Release**
   - `private.credit_ship_breakdown_items_for_job(p_job_id, p_job_report_id)` commits staged decisions and logs `fleet.ship_breakdown_event` audit records on report release, while retaining the ADR-0040 checklist auto-credit fallback only for unstaged items.
