# Migration review: 20261226T044757Z_scope-periodical-report-only-intent

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary

Updates `api.job_report_survey_line_upsert` to support explicit `'credit'` and `'report_only'` schedule-intent modes alongside `'partial'` and `'advance_complete'`, clearing `is_advance_survey` and `advance_mode` whenever a periodical survey line is switched to report-only (non-crediting, non-partial) so TOCA/COF/report-only periodical scope items do not pollute `fleet.survey_audit` or falsely flag as advance surveys.

## Destructive changes

None. Function replacement only (`CREATE OR REPLACE FUNCTION`).

## Rollback / Forward-Fix Strategy

Safe to roll back or forward-fix via a subsequent `CREATE OR REPLACE FUNCTION api.job_report_survey_line_upsert` migration restoring the prior function body; no table schema or existing row data is mutated by this migration.
