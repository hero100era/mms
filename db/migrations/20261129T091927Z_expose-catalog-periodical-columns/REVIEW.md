# Migration review: 20261129T091927Z_expose-catalog-periodical-columns

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary

Additive column projections on existing read-only `security_invoker` views:
- `api.ship_survey_audits`: exposes `sac.is_periodical AS survey_catalog_is_periodical`
- `api.survey_audit_catalog`: exposes `certificate_type_code`, `survey_audit_type_code`, `is_statutory`, `is_mandatory`, `is_periodical`

## Destructive changes

None.

## Rollback / Forward-Fix Strategy

Forward-fix migration recreating `api.ship_survey_audits` and `api.survey_audit_catalog` with the prior column lists if needed; both views are read-only projections with no table/data mutation.
