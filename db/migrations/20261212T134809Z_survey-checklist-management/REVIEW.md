# Migration review: 20261212T134809Z_survey-checklist-management

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP VIEW / DELETE FROM — ADR-0040 — Drops `api.report_templates` in `pre.sql` before `core.checklist_section.survey_catalog_id` is removed (recreated in `schema.sql`), and clears unversioned pre-production seed rows from `core.checklist_section` / `CLS-AS-01` so `template_version_id NOT NULL` can be applied and re-seeded cleanly with version 1.
allow-destructive: ALTER TABLE DROP COLUMN / DROP INDEX / DROP CONSTRAINT — ADR-0040 — Moves `core.checklist_section` ownership from `survey_catalog_id` / `report_template_code` to `template_version_id` (`core.checklist_template_version`), drops obsolete indexes, and updates `checklist_item_referenced_item_id_fkey` to `ON DELETE SET NULL`.
allow-destructive: DROP FUNCTION / CREATE OR REPLACE FUNCTION / REVOKE — ADR-0040 — Replaces checklist/report `private.*` and `api.*` views/functions in place and replaces old function signatures (`checklist_section_upsert`, `checklist_item_upsert`, `job_report_checklist_entry_upsert`, `job_report_checklist_section_batch_result`, `job_report_checklist_particular_update`, `report_template_detail`) with versioned ADR-0040 signatures.

## Rollback / Forward-fix Strategy

Forward-fix: revert the `core` and `survey` checklist schema additions and restore previous `api` / `private` checklist RPC signatures in a follow-up migration. All `core.checklist_section` seed data is idempotently recreated by `db/seed/010_core_reference.sql`.
