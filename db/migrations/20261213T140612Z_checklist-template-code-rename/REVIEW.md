# Migration review: 20261213T140612Z_checklist-template-code-rename

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP VIEW — checklist-template-code-rename — Drops `api.report_templates` in `pre.sql` so `core.checklist_template_version.report_template_code` can be renamed to `checklist_template_code`, then recreates the view with grants in `schema.sql`.
allow-destructive: ALTER TABLE DROP CONSTRAINT — checklist-template-code-rename — Drops `checklist_template_version_report_template_code_fkey` in `pre.sql` before renaming the column and recreates `checklist_template_version_checklist_template_code_fkey` (`NOT VALID` then `VALIDATE`) in `schema.sql`.
allow-destructive: DROP FUNCTION / REVOKE — checklist-template-code-rename — Replaces `api.checklist_section_upsert` and `api.job_survey_line_initialize` to rename `p_report_template_code` to `p_checklist_template_code` without changing column semantics or data.

## Rollback / Forward-fix Strategy

Forward-fix: rename `core.checklist_template_version.checklist_template_code` back to `report_template_code` and restore prior `p_report_template_code` parameter names in `api` / `private` functions via a follow-up migration.
