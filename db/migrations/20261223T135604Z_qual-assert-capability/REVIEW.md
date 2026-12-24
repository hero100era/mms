# Migration review: 20261223T135604Z_qual-assert-capability

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason. (None — `CREATE OR REPLACE FUNCTION` only.)
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`. (None — function-body only.)
- [x] Backfills are in `post.sql` and are idempotent. (None needed; `iam.capability` rows are already seeded in `db/seed/020_iam_reference.sql`.)
- [x] Regulated-data impact reviewed. (Role sets are 100% identical to the prior hardcoded `assert_role_in` arrays; error code `42501` / `insufficient_privilege` is preserved.)
- [x] `nontx.sql` statements are independent of the transactional part. (No `nontx.sql` changes.)
- [x] Round-trip plan is empty (the generator checks this).

## Rollback / forward-fix strategy

Forward-fix only: re-apply a `CREATE OR REPLACE FUNCTION` migration restoring `private.assert_role_in(array[...])` for the four `api.*` qualification functions (`activity_monitoring_record_create`, `practical_training_log_record`, `practical_training_log_sign_off`, `staff_matrix_save`). No table schema or data is modified.

## Destructive changes

None.
