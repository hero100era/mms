# Migration review: 20261231T134811Z_pa1-remove-compat

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary
- ADR-0046 PA-1 (D-15): Removes backward-compatibility constructs C1–C9 in the database layer.
- Enforces strict canonical certificate matrix operation keys in `private.normalize_cert_matrix_operation` (unknown keys raise `invalid_operation_code` / `22023`).
- Removes legacy `PLAN_APP` / `MTS_REV` pattern branches and inactive catalog rows (`PLAN_APP`, `MTS_REV`, `OTHER`, `CHE`, `MIL`).
- Drops legacy `core.checklist_item.required_notation_id` column, FK, index, gate, and `p_required_notation_id` parameter from `api.checklist_item_upsert`.

## Destructive changes

allow-destructive: ALTER TABLE core.checklist_item DROP COLUMN required_notation_id; DROP CONSTRAINT checklist_item_notation_fk; DROP INDEX checklist_item_notation_ix; DROP FUNCTION api.checklist_item_upsert(integer, integer, text, text, text, integer, text, boolean, integer, integer, text, text, text, integer) — ADR-0046 D-15 — Pre-production prototype; no backward compatibility. Superseded by checklist item applicability conditions (`notation_code`).

## Rollback / Forward-Fix Strategy
- Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`); dev/test databases reset via `npm run db:reset -- --force`.
