# Migration Review — `report-line-require-row-version`

- **Reviewed by**: Engineering Review (125a90a follow-up, F-04)
- **Reviewed at**: 2026-12-25
- **Risk level**: Low (function-body-only `CREATE OR REPLACE FUNCTION` on 3 report-line upsert RPCs; no DDL or data changes)

## Summary of Changes
1. **Survey-line optimistic concurrency (`api.job_report_survey_line_upsert`)**: Rejects `NULL` `p_expected_row_version` on updates (`p_survey_line_id IS NOT NULL`) with SQLSTATE `22023` (`expected_row_version_required`) while keeping inserts version-free.
2. **Finding-line optimistic concurrency (`api.job_report_finding_line_upsert`)**: Locks the target row `FOR UPDATE`, raises `finding_line_not_found` (`P0002`) when absent, rejects `NULL` `p_expected_row_version` (`22023`), and raises `stale_row_version` (`40001`) on mismatch.
3. **Certificate-line optimistic concurrency (`api.job_report_certificate_line_upsert`)**: Locks the target row `FOR UPDATE`, raises `certificate_line_not_found` (`P0002`) when absent, rejects `NULL` `p_expected_row_version` (`22023`), and raises `stale_row_version` (`40001`) on mismatch.

## Rollback / Forward-Fix Strategy
- **Forward-fix**: All changes are `CREATE OR REPLACE FUNCTION` with unchanged parameter signatures, so any adjustment can be delivered cleanly as a subsequent migration without downtime.
- **Rollback**: A follow-up migration can restore the prior nullable version-check bodies if an emergency caller requires temporary leniency.

## Verification Checklist
- [x] Round-trip `db:plan` clean (no schema drift)
- [x] `SECURITY DEFINER` functions set `search_path = ''` and revoke `PUBLIC` execute
- [x] `db:check`, `db:baseline:verify`, `release:check`, and `db:test` (including `db/tests/report_line_concurrency.sql`) verified
