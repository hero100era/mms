# Migration review: 20261215T042932Z_survey-line-report-only

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Replaces `private.post_released_report` (sealing `survey.survey_line.posted_report_id` on completed non-crediting report-only lines while leaving `fleet.survey_audit` and `fleet.survey_cycle` untouched) and `api.job_report_survey_line_upsert` (avoiding auto-creating `fleet.survey_audit` when adding an unscheduled periodical catalog item as report-only).

## Rollback / Forward-fix

Forward-only function replacement: no table schema, data, or privilege changes. To revert, issue a forward-fix migration restoring the prior definitions of `private.post_released_report` and `api.job_report_survey_line_upsert`.
