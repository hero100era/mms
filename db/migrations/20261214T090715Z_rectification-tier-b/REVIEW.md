# Migration Review — 20261214T090715Z_rectification-tier-b

- **Owner Decisions implemented**:
  - **R-19**: Enforces strict four-eyes on onboard-locked certificate replacement (`api.job_certificate_line_withdraw_and_replace` restricted to `onboard_approved` and non-reviewer authors; persists `last_review_decision` and `last_review_comments` on `survey.job_report`).
  - **R-21**: Removes `void` on released reports (`api.job_report_void`, `'voided'` status/event, `core.report_amendment_reason.allows_void`), relying on Amendments + forward-only Compensating Jobs.
  - **J-01**: Adds competence matrix hard blocker (`private.assert_job_competence`) with four-eyes-approved case-by-case manual bypass (`survey.job_competence_bypass`).
  - **R-24 / RLS-01**: Adds org-admin-configurable client portal party-role visibility (`party.organization.portal_visible_party_roles`, `private.ext_can_read_ship`, `api.organization_portal_visibility_set`).
  - **RA-01**: Adds shared four-eyes governance workflow (`iam.privileged_change`, `api.privileged_change_*`).

allow-destructive: DROP COLUMN / DROP VIEW / DROP FUNCTION / DROP CONSTRAINT — rectification-tier-b — Intentionally removes `api.job_report_void`, `core.report_amendment_reason.allows_void`, and `'voided'` status/event per Owner Decision R-21 (no void on released reports); drops and recreates `api.organizations` and `api.report_amendment_reasons` views to update exposed columns.

## Rollback / Forward-Fix Strategy
- Forward-only migration: if any policy or guard adjustment is needed, deploy a subsequent forward-fix migration.
- New tables (`iam.privileged_change`, `survey.job_competence_bypass`) and columns (`party.organization.portal_visible_party_roles`, `survey.job_report.last_review_decision`, `survey.job_report.last_review_comments`) are additive with safe defaults.
- Dropped objects (`api.job_report_void`, `core.report_amendment_reason.allows_void`) are intentional removals under Owner Decision R-21 (no released-report voiding).
