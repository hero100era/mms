# Migration Review: class-admission-custom-and-standing-blockers

## Summary
- **Layer 2 (Case-Specific Custom Blockers)**: Adds `source` (`baseline | standing_rule | custom`) and `standing_rule_id` to `survey.class_admission_requirement`, plus audited `api.class_admission_add_requirement` and `api.class_admission_remove_requirement` RPCs while protecting immutable IACS baseline gates from deletion.
- **Layer 3 (Additive Standing Overlay Rules + Unified Condition Engine)**: Adds `core.class_admission_standing_rule` and `core.class_admission_standing_rule_condition` as the 5th consumer of `private.evaluate_ship_condition` (31-type catalog, `condition_group` DNF, fail-open on Kleene `UNKNOWN` with verification warning), along with `api.class_admission_standing_rules`, `api.class_admission_standing_rule_conditions`, and audited CRUD RPCs.

## Safety & Verification
- **Locking / Downtime**: Additive DDL only (`create table`, `add column ... default 'baseline'`, `create or replace function/view`); safe for online rollout.
- **Security / RLS**: RLS enabled on both new `core.*` tables with internal-role `SELECT` policies; all write RPCs use `security definer`, `set search_path = ''`, explicit role checks (`int_compliance`, `int_manager`, `int_sysadmin`), and `private.emit_event` audit logging.
- **Rollback**: Drop new views/functions/tables and columns if needed prior to data creation.

Status: REVIEWED

allow-destructive: recreate api.class_admission_requirements view to expose source and standing_rule_id columns
