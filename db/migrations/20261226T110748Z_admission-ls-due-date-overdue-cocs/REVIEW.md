# Migration review: 20261226T110748Z_admission-ls-due-date-overdue-cocs

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary

Updates `private.eval_class_admission_requirements` to replace the combined `has_overdue_surveys_or_cocs` flag with `ls_due_date` (automatically triggering the PR1A A.1.4.1 Age-15 overdue gate when `ls_due_date < request_received_date` and recording `due_date`) plus `has_overdue_cocs` for overdue Conditions of Class.

## Destructive changes

None. Function replacement only (`CREATE OR REPLACE FUNCTION`).

## Rollback / Forward-Fix Strategy

Safe to roll back or forward-fix via a subsequent `CREATE OR REPLACE FUNCTION private.eval_class_admission_requirements` migration restoring the previous function body; no table schema or persisted row data is altered.
