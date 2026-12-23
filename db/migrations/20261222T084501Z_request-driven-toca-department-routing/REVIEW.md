# Migration review: request-driven-toca-department-routing

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary
- Links `survey.class_admission_assessment` 1:1 to `survey.survey_request` (`survey_request_id` FK + unique partial index) for request-driven TOCA/COF auto-scoping.
- Adds `owner_department_type` (`ho_toca`, `plan_approval_centre`, `local_office`) to `survey.class_admission_requirement` and enforces department-routed sign-offs via `private.user_in_department`.
- Adds `private.sync_request_class_admission` and `api.survey_request_configure_admission`, auto-seeding `REQUIRED` statutory certificates and inserting derived scope items into `survey.survey_request_item`.
- Adds TOCA HO initiation hard blocker (`toca_ho_initiation_incomplete`) in `private.report_completeness_issues` and automatic Interim `CL` issuance on job report release in `private.post_released_report`.

## Destructive changes

allow-destructive: DROP VIEW api.class_admission_assessments / api.class_admission_requirements — ADR-0046 — PostgreSQL requires dropping and recreating views when inserting new columns (`survey_request_id`, `owner_department_type`) in the middle of the view column list; views hold no persisted data and are recreated immediately in the same transaction.

## Rollback / Forward-Fix Strategy
Forward-fix preferred: restore prior view definitions and drop the additive `survey_request_id` / `owner_department_type` columns and `api.survey_request_configure_admission` / `private.sync_request_class_admission` / `private.user_in_department` functions in a follow-up migration if needed; no existing table data is destructively altered.
