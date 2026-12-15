# Migration review: 20261215T084943Z_finding-risk-mitigation

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP FUNCTION IF EXISTS job_report_finding_line_upsert(uuid, uuid, uuid, text, boolean, date, text, date, text, text, text, text, uuid, timestamptz, uuid) — ADR-0029/ADR-0039 — Replaced by 16-parameter overload adding optional `p_risk_mitigation text default null` (backward-compatible default) to record Justification & Interim Risk Mitigation when issuing, editing, or postponing Conditions of Class and Statutory Conditions.

## Rollback / Forward-fix

Forward-only additive schema and function/view update: adds nullable `risk_mitigation text` to `survey.finding_line` and `fleet.finding_comment`, appends `risk_mitigation` to `api.ship_finding_comments`, exposes `riskMitigation` in `private.report_build_snapshot`, persists `risk_mitigation` in `private.post_released_report` and `api.finding_comment_postpone`, and extends `api.job_report_finding_line_upsert` with optional `p_risk_mitigation`.
