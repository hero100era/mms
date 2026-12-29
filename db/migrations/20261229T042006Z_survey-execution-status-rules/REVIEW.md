# Migration review: 20261229T042006Z_survey-execution-status-rules

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason. (None — function-only `CREATE OR REPLACE` changes.)
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`. (None — no table/index/constraint DDL.)
- [x] Backfills are in `post.sql` and are idempotent. (None required.)
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part. (None.)
- [x] Round-trip plan is empty (the generator checks this).

## Summary

1. **`api.job_report_survey_line_upsert`**: Rejects `execution_status = 'postponed'` on non-periodical survey lines (where `survey_audit_id IS NULL`) with `postponement_requires_periodical_survey` (`22023`), and clears `postponement_date` on non-periodical lines.
2. **`private.report_completeness_issues`**:
   - Adds `survey_line_status_not_final` blocking Onboard Statement approval and report submission while any scoped survey line remains `scheduled` or `executing`.
   - Switches check `7g` (`postponement_extension_required`) to `LEFT JOIN fleet.survey_audit` so any legacy non-periodical line left as `postponed` is also blocked.

## Rollback / Forward-fix

Safe to forward-fix by restoring the prior definitions of `api.job_report_survey_line_upsert` and `private.report_completeness_issues`; no table schema or existing row data is mutated.

## Destructive changes

None.
