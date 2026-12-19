# Migration review: 20261219T125522Z_rr-due-date-rules

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP CONSTRAINT — ADR-0043 — Widening `retroactive_requirement_due_rule_ck` and `retroactive_requirement_due_rule_fields_ck` on `core.retroactive_requirement` to add `first_survey_any_on_or_after` (IMO MSC.1/Circ.1290 First Survey) and `first_intermediate_or_renewal_on_or_after` (IACS/MARPOL standard).

## Rollback / Forward-fix strategy

Forward-fix preferred: widening the CHECK constraints is strictly additive and backwards-compatible with all existing retroactive requirement rows. Any subsequent adjustment to due-date resolution can be issued via a forward-fix migration updating `private.compute_retroactive_due_date`.
