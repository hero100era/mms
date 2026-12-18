# Migration review: 20261218T112814Z_flag-national-matrix-items

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: Drops and recreates api.certificate_types, api.survey_audit_catalog, and api.plan_approval_types views in the same transaction to append the nullable flag_code column (and left-join certificate_type_code on api.plan_approval_types); no underlying table data is dropped.

## Rollback / Forward-Fix Strategy

- **Rollback:** Drop the three new `api.flag_national_*_add` functions, recreate `api.certificate_types`, `api.survey_audit_catalog`, and `api.plan_approval_types` without `flag_code`, and drop the additive `flag_code` columns and partial indexes from `core.certificate_type`, `core.survey_audit_catalog`, and `core.plan_approval_type` after removing any flag-specific national rows.
