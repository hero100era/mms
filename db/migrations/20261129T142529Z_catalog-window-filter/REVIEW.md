# Migration review: 20261129T142529Z_catalog-window-filter

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed (read-only `security_invoker = true` view `api.survey_audit_catalog` appends window interval text and `has_window_period` predicate; RLS on `core.survey_audit_catalog` unchanged).
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary

Extends `api.survey_audit_catalog` with `window_before`, `window_after`, and `has_window_period` so `/ships/:id` schedule creation can filter the catalog dropdown strictly to periodical surveys that define a window period.

## Destructive changes

None.

## Rollback / Forward-Fix Strategy

Forward-fix migration running `CREATE OR REPLACE VIEW api.survey_audit_catalog` without the trailing window columns if needed.
