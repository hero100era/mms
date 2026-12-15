# Migration review: 20261215T080356Z_findings-management

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP FUNCTION IF EXISTS job_report_finding_line_upsert(uuid, uuid, uuid, text, boolean, date, text, date, text, text, text, text, uuid, timestamptz) — ADR-0029/ADR-0039 — Replaced by 15-parameter overload adding optional `p_flag_concurrence_doc_id uuid default null` (backward-compatible default) to support statutory postponement Flag Concurrence and evidence document linkage on staged report findings.

## Rollback / Forward-fix

Forward-only additive schema and function/view updates: adds `commenced_date` and `completed_date` columns (with `job_dates_ck` check) to `survey.job` and appends them to `api.jobs`; adds `api.job_update_dates`; appends `severity`, `regulatory_reference`, and `flag_concurrence_doc_id` to `api.ship_finding_comments`; aligns `private.post_released_report` finding issue dates with the job's survey completion date; removes mandatory `severity` requirement from Gate 4 (`finding_incomplete`); enriches `private.report_build_snapshot` with breakdown node and Flag Concurrence metadata; and updates `api.job_report_finding_line_upsert` with optional `p_flag_concurrence_doc_id` and ADR-0029 postponement guards.
