# Migration review: 20261213T034047Z_org-chart-and-entra-sync

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP INDEX — checklist-management — Replaces `checklist_template_version_one_published_uk` with `checklist_template_version_published_eff_uk` (created concurrently in `nontx.sql` on `(report_template_code, effective_from)`).
allow-destructive: DROP CONSTRAINT — survey-job-reporting — Recreates `checklist_entry_finding_fk`, `checklist_entry_jc_fk`, and `checklist_entry_evidence_entry_fk` as `NOT VALID` then `VALIDATE` with updated delete/composite FK semantics (`survey.finding_line(job_id, id)` added in `pre.sql`).
allow-destructive: DROP FUNCTION / REVOKE — checklist-and-org-chart — Replaces the prior `api.job_report_checklist_entry_upsert` signature with the updated signature and revokes `api.job_checklist_post_approval_update` execute from `int_compliance` to match `db/src/api/47_job_reports.sql`.

## Rollback / Forward-fix Strategy

Forward-fix: revert the `core`, `iam`, `audit_trail`, `survey`, `private`, and `api` additions and restore prior `api` / `private` checklist function signatures and `checklist_template_version_one_published_uk` index in a follow-up migration.

