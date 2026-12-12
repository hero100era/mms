# Migration review: 20261212T060146Z_survey-job-reporting-workflow

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP POLICY finding_line_ext_read; REVOKE SELECT ON api.jobs / survey.finding_line FROM ext_user; DROP CONSTRAINT ... ON DELETE CASCADE (replaced by ON DELETE RESTRICT) — ADR-0039 — Pre-production security hardening (R7, R8, R9, R12) replacing unsafe client access and cascade deletes with client-safe snapshot views and restrict FKs.

## Rollback / forward-fix strategy

Forward-fix preferred (ADR-0032): all new tables (`core.report_workflow_type`, `core.report_document_requirement`, `core.report_amendment_reason`, `survey.job_report`, `survey.job_report_event`) and API views/RPCs are additive; any constraint or policy adjustment is shipped as a subsequent forward migration via `npm run db:plan`.
