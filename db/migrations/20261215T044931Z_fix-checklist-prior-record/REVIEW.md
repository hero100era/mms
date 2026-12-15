# Migration review: 20261215T044931Z_fix-checklist-prior-record

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Replaces `private.checklist_insert_entry_with_particulars` to copy `v_prior` fields into typed scalar variables when `v_has_prior` is true, preventing SQLSTATE `55000` (`record "v_prior" is not assigned yet`) when `p_survey_audit_id` is null and `core.checklist_item_particular` rows exist.

## Rollback / Forward-fix

Forward-only function replacement: no table schema, data, or privilege changes. To revert, issue a forward-fix migration restoring the prior definition of `private.checklist_insert_entry_with_particulars`.
