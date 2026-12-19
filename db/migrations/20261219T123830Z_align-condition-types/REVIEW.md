# Migration review: 20261219T123830Z_align-condition-types

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP CONSTRAINT / DROP FUNCTION — ADR-0043 — Widening condition_type CHECK constraints on core.checklist_section_condition, core.checklist_item_condition, and core.retroactive_requirement_condition to the unified 23-type maritime applicability set, and replacing the internal private.evaluate_condition_clause signature to accept deadweight, length_oa, contract_date, build_date, and ship_age.

## Rollback / Forward-fix strategy

Forward-fix preferred: widening the CHECK constraints is strictly additive and backwards-compatible with all existing condition rows. If a condition type needs adjustment, issue a follow-up migration updating the CHECK constraint and evaluator functions (`private.evaluate_condition_clause`, `private.evaluate_item_applicability`, `private.validate_condition_definition`, `private.eval_retroactive_requirement_for_ship`).
