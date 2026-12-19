# ADR-0043: Retroactive Requirements Management

- **Status:** Accepted
- **Date:** 2026-12-19

## Context

IMO resolutions (SOLAS, MARPOL, Load Line, BWM, AFS, IGF amendments), IACS Unified Requirements, Flag State circulars, and Class Rule amendments frequently introduce **retroactive requirements** that apply to *existing* ships based on keel-laid, contract, or build dates, vessel type, tonnage/length, flag, class notations, or fitted equipment. Each vessel's compliance deadline is typically either a fixed date or the first scheduled periodical/renewal/dry-docking survey on or after the effective date (often subject to a hard `not_later_than_date` cap).

MMS already seeds `('R', 'Retroactive Requirement')` in `core.finding_type` and supports staged finding verification and release-only commits in `survey.finding_line` → `fleet.finding_comment` (ADR-0029, ADR-0039). However, without a central rule catalog and applicability engine, retroactive requirements had to be typed manually per vessel, risking inconsistent due dates, missed ships on registration/flag change, and lack of auditability for verified N/A or Flag-exempted vessels.

## Decision

1. **Central Rule Catalog (`core.*`)**:
   - `core.retroactive_requirement`: Stores authoritative rule metadata (`code`, `title`, `description`, `verification_guidance`, `source_authority`, `requirement_category`, `convention_code`, `flag_code`, `regulatory_reference`), due-date rule (`fixed_date`, `first_survey_on_or_after`, `next_drydock_on_or_after`, `immediate`, optional `due_survey_catalog_id`, `fixed_due_date`, `not_later_than_date`), optional plan-approval linkage (`requires_plan_approval`, `plan_approval_type_code`), and four-eyes governance (`draft` → `published` → `superseded`/`withdrawn`, `approved_by <> created_by`).
   - `core.retroactive_requirement_condition`: Reuses the DNF (`condition_group` OR of ANDs) applicability engine from ADR-0040 (`vessel_type_iacs`, `vessel_type_mms`, `gt_gte`/`gt_lt`, `dwt_gte`/`dwt_lt`, `length_gte`/`length_lt`, `keel_laid_*`, `contract_date_*`, `build_date_*`, `flag_code`, `notation_code`, `space_type`, `equipment_type`).
   - `core.retroactive_requirement_certificate`: Links affected `core.certificate_type` codes so vessel certificates are linked automatically during rollout.

2. **Ship-Level Ledger Linked to `fleet.finding_comment` (`fleet.ship_retroactive_requirement`)**:
   - Enforces `UNIQUE (ship_id, retroactive_requirement_id)` for idempotent fleet rollouts and per-ship re-evaluations.
   - Records `applicability_status` (`applicable`, `not_applicable_verified`, `exempted`, `superseded`), `applicability_snapshot` (JSONB of vessel particulars/notations/equipment at evaluation time), `computed_due_date`, `due_survey_audit_id`, `exemption_document_id`, and `finding_comment_id`.
   - When `applicable`, automatically creates and maintains a linked `fleet.finding_comment` (`finding_type = 'R'`, `is_private = false`), populates `fleet.finding_comment_certificate` and `fleet.finding_comment_survey_audit`, and preserves manual `not_applicable_verified` / `exempted` overrides across subsequent rollouts.

3. **Survey Execution, Release Closure & Overdue Gate (Gate 7o)**:
   - Attending surveyors verify, postpone, or close open RRs via the existing `survey.finding_line` workflow; on report release, `private.finding_comment_apply_close` and `private.post_released_report` stamp `closed_job_id`, `closed_report_id`, and `closed_at` on `fleet.ship_retroactive_requirement`.
   - **Gate 7o (`overdue_retroactive_requirement`)**: In `private.report_completeness_issues`, an overdue retroactive requirement linked to a certificate type blocks full-term (`FT`) issuance (`IS`) or endorsement (`EN`) of that certificate unless closed (`C`) or validly postponed (`P`, `postponed_due_date >= current_date`) in the report.

## Consequences

- HO Technical/Compliance can author a single regulatory requirement, preview affected vessels with dynamically resolved due dates, enforce four-eyes publication, and roll it out idempotently across the fleet.
- Shipowners see applicable/overdue retroactive requirements on `/ships/:id` under existing RLS (`private.ext_can_read_ship`).
- Verified N/A exclusions and Flag exemptions remain auditable without cluttering active survey findings.
