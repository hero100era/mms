# Migration review: 20261226T020631Z_add-is-self-propelled-condition

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: ALTER TABLE certificate_type_applicability_condition DROP CONSTRAINT cert_type_app_cond_type_ck — COND-SELF-PROP — Recreated in same transaction adding is_self_propelled to the unified 32-type condition catalog.
allow-destructive: ALTER TABLE checklist_item_condition DROP CONSTRAINT checklist_item_condition_type_ck — COND-SELF-PROP — Recreated in same transaction adding is_self_propelled to the unified 32-type condition catalog.
allow-destructive: ALTER TABLE checklist_section_condition DROP CONSTRAINT checklist_section_condition_type_ck — COND-SELF-PROP — Recreated in same transaction adding is_self_propelled to the unified 32-type condition catalog.
allow-destructive: ALTER TABLE class_admission_standing_rule_condition DROP CONSTRAINT class_adm_sr_cond_type_ck — COND-SELF-PROP — Recreated in same transaction adding is_self_propelled to the unified 32-type condition catalog.
allow-destructive: ALTER TABLE retroactive_requirement_condition DROP CONSTRAINT retroactive_req_cond_type_ck — COND-SELF-PROP — Recreated in same transaction adding is_self_propelled to the unified 32-type condition catalog.
allow-destructive: DROP FUNCTION IF EXISTS ship_update_particulars(uuid, integer, text, text, date, numeric, integer, numeric, text, text, boolean, boolean, boolean, integer, integer, boolean, integer, text, text, text) — COND-SELF-PROP — Replaced in same transaction with 21-parameter overload adding optional p_is_self_propelled boolean default null.

## Rollback / Forward-Fix Strategy

- **Forward-fix preferred**: All changes are additive (`fleet.ship.is_self_propelled boolean default true`, expanded condition enum, and appended `api.ships` column / optional `ship_update_particulars` parameter). Roll forward with a follow-up migration if any adjustment is needed.
- **Database rollback (if needed)**: Restore from the pre-migration PostgreSQL snapshot / PITR taken before deployment and redeploy commit `ebbe40c`.
