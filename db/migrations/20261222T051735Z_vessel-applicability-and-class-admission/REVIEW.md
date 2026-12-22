# Migration review: vessel-applicability-and-class-admission

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP CONSTRAINT checklist_section_condition_type_ck — ADR-0046 — Widening existing condition_type CHECK constraint to the unified 31-type ship applicability catalog (strict superset of prior 23 types; immediately re-added in same transaction).
allow-destructive: DROP CONSTRAINT checklist_item_condition_type_ck — ADR-0046 — Widening existing condition_type CHECK constraint to the unified 31-type ship applicability catalog (strict superset of prior 23 types; immediately re-added in same transaction).
allow-destructive: DROP CONSTRAINT retroactive_req_cond_type_ck — ADR-0046 — Widening existing condition_type CHECK constraint to the unified 31-type ship applicability catalog (strict superset of prior 23 types; immediately re-added in same transaction).
allow-destructive: DROP FUNCTION api.ship_update_particulars — ADR-0046 — Recreated in same transaction with additional optional statutory particular parameters (default NULL) for regulatory applicability inputs.
allow-destructive: DROP FUNCTION api.ship_create — ADR-0046 — Recreated in same transaction with optional statutory particular parameters and RINA direct-bypass guard.
allow-destructive: DROP FUNCTION api.survey_request_item_update — ADR-0046 — Recreated in same transaction with class admission link preservation.

## Rollback / Forward-Fix Strategy

Forward-fix only: all new tables (`core.certificate_type_applicability_condition`, `fleet.ship_applicability_assessment`, `fleet.ship_applicability_item`, `fleet.class_admission_case`, `fleet.class_admission_requirement`, `fleet.class_admission_decision`) and columns are additive, and all 4 widened `*_condition_type_ck` constraints are strict supersets of existing rows. If a rule or function needs adjustment, ship a follow-up forward migration.
