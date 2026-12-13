# Migration review: 20261213T121216Z_survey-window-verification-fixes

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP CONSTRAINT — survey-window-verification-fixes — Replaces `survey_audit_extension_basis_ck`, `survey_schedule_event_type_ck`, and `survey_line_advance_mode_ck` via `NOT VALID` then `VALIDATE` to update allowed enum/check values (`iacs_ur_z21`, `force_majeure_class`, `window_recomputed`, `completed_overdue`, `harmonisation_broken`, `keep_expiry_add_surveys`, `amend_expiry`).
allow-destructive: DROP FUNCTION / REVOKE — survey-window-verification-fixes — Replaces `private.survey_window`, `api.survey_extension_grant`, `api.ship_survey_audit_create`, and `api.job_report_survey_line_upsert` signatures to match updated survey-window verification rules and parameters.
allow-destructive: DROP VIEW — survey-window-verification-fixes — Drops and recreates `api.ship_survey_audits`, `api.ship_survey_cycles`, `api.survey_overdue_worklist`, and `api.survey_schedule` with updated columns (`is_provisional`, `completed_for_cycle`, `earliest_applicable_from`, etc.).

## Rollback / Forward-fix Strategy

Forward-fix: revert the `core.flag`, `core.survey_audit_catalog`, `fleet.survey_cycle`, `fleet.survey_audit`, `fleet.survey_schedule_event`, and `survey.survey_line` schema additions/check updates and restore previous `private` / `api` function and view definitions in a follow-up migration.
