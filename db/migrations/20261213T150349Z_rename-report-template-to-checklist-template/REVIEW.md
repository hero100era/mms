# Migration review: 20261213T150349Z_rename-report-template-to-checklist-template

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP VIEW — rename-report-template-to-checklist-template — Drops `api.report_templates` in `pre.sql` before replacing `core.report_template` with `core.checklist_template` and creating `api.checklist_templates`.
allow-destructive: ALTER TABLE DROP CONSTRAINT — rename-report-template-to-checklist-template — Drops `checklist_template_version_checklist_template_code_fkey` and `checklist_entry_report_by_fk` in `pre.sql` before recreating constraints (`NOT VALID` then `VALIDATE`) against `core.checklist_template` and `recorded_by`.
allow-destructive: DROP TRIGGER / DROP TABLE — rename-report-template-to-checklist-template — Drops `report_template_audit_capture` and `core.report_template CASCADE` before creating `core.checklist_template`.
allow-destructive: DROP FUNCTION / REVOKE — rename-report-template-to-checklist-template — Replaces `api.report_template_*` functions with `api.checklist_template_*` and updates `api.job_report_checklist_*` functions for `recorded_by` / `recorded_at`.

## Rollback / Forward-fix Strategy

Forward-fix: revert `core.checklist_template` / `api.checklist_template*` and `survey.checklist_entry.recorded_by/at` back to their prior names in a follow-up migration.
