# Migration review: 20261215T012049Z_rectification-review-f01-f15

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`. (No table/index/constraint DDL in this migration.)
- [x] Backfills are in `post.sql` and are idempotent. (No backfill required.)
- [x] Regulated-data impact reviewed. (Tightens RLS, four-eyes SoD, deficiency closure/postponement validation, certificate issuance authority, and provisional schedule validity.)
- [x] `nontx.sql` statements are independent of the transactional part. (No `nontx.sql` needed.)
- [x] Round-trip plan is empty (the generator checks this).

allow-destructive: REVOKE EXECUTE ON FUNCTION private.assert_valid_ship_document FROM PUBLIC — rectification-review-f01-f15 — Explicitly revokes default PUBLIC execute privilege on the new private helper function per MMS security policy (zero PUBLIC execute); no existing role privileges or schema objects are dropped.

## Summary of Changes (Code Review Findings F-03 through F-10)
- **F-03 / F-04 / F-05**: Adds `private.assert_valid_ship_document(...)` (enforces `active` status, clean latest version scan, and ship/job/org ownership) and hardens `api.finding_comment_close` (requires verified evidence doc plus field-job attendance or approved/released report and active/post-draft job status) and `api.finding_comment_postpone` (requires non-null future extending date within 6 months non-statutory / 5 years statutory and verified flag concurrence doc when provided).
- **F-06**: Unifies external portal visibility enforcement through `private.ext_can_read_ship(...)` (and `portal_visible_party_roles` join on write-side survey request checks) across `fleet.ship_breakdown_*` policies, `survey.job` `job_ext_read`, `private.can_read_document`, `api.client_job_reports`, `api.survey_request_*`, and `api.ship_notation_preview_string`.
- **F-07**: Restricts `api.ship_certificate_create` with `issuing_society_code = 'MMS'` to `int_manager`/`int_sysadmin` while preserving external-society / vessel onboarding.
- **F-08 / F-09**: Fails closed when `lead_user_id` or `reviewer_user_id` is unassigned in `private.assert_release_sod`, `api.job_report_open`, `api.job_report_onboard_approve`, and `api.job_report_review`; removes the `int_manager` bypass on `api.job_report_review`; requires designated reviewer identity and `release_action_code` authority/qualification when returning an `approved` report.
- **F-10**: Guards `api.survey_schedule.certificate_validity_status` to return `'provisional'` for provisional cycles and excludes provisional cycles from `api.survey_overdue_worklist`.

## Rollback / Forward-Fix Strategy
- Forward-only migration: all changes are `CREATE OR REPLACE FUNCTION`, `CREATE OR REPLACE VIEW`, `ALTER POLICY`, and `REVOKE EXECUTE ... FROM PUBLIC` with no destructive schema changes. If a guard or policy adjustment is needed later, deploy a forward-fix migration.
