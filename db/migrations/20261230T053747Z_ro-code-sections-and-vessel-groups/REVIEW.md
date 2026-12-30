# Migration review: 20261230T053747Z_ro-code-sections-and-vessel-groups

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: ALTER TABLE matrix_column DROP CONSTRAINT matrix_column_section_ck — RO-CODE-APP2 — Replacing section CHECK constraint to expand allowed values to include first-class auditor and plan_approval sections (strictly widening; re-added NOT VALID then VALIDATE).
allow-destructive: ALTER TABLE matrix_row DROP CONSTRAINT matrix_row_section_ck — RO-CODE-APP2 — Replacing section CHECK constraint to expand allowed values to include first-class auditor and plan_approval sections (strictly widening; re-added NOT VALID then VALIDATE).

## Rollback / forward-fix

Forward-fix only: the expanded section CHECK constraints are strictly backward-compatible with all existing rows (`class`, `class_module`, `statutory`, `technical`). If a future change needs to revert `auditor` or `plan_approval` rows back to `technical`, update `qual.matrix_row.section` and `qual.matrix_cell_rule` in a forward migration before tightening the CHECK constraint.
