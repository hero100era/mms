# Migration Review: multi-type-vessels

## Summary
Implements Option A multi-type vessel support across `fleet`, `private`, and `api` schemas (e.g. Oil/Chemical Tankers holding both `OT` and `CT`):
- Adds `fleet.ship_additional_type` with FK constraints to `fleet.ship`, `core.vessel_type_iacs`, and `core.vessel_type_mms`, audit triggers, RLS policies (`ship_additional_type_staff_read`, `ship_additional_type_ext_read`), and read grants.
- Adds `private.ship_all_types_iacs(uuid)` and `private.ship_all_types_mms(uuid)` helpers returning primary + additional ship types.
- Replaces single-type `private.pa_scope_col(text)` with multi-type `private.pa_ship_scope_cols(uuid)` and `private.pa_ship_applicable_scope_cols(uuid, text)` (respecting `qual.matrix_cell_rule.is_applicable`).
- Updates Surveyor qualification (`private.assert_job_assignee_eligible`, `api.job_assignable_staff`), Plan Approval qualification (`private.pa_user_qualified_for_project_discipline`, `private.pa_assert_qualified_for_revision`), condition evaluator (`private.evaluate_ship_condition`), flag delegation (`private.evaluate_flag_authorization`), class notations (`private.validate_ship_notation_assignment`), ship breakdown (`private.instantiate_ship_breakdown`), job report required documents, TOCA ESP detection, and audit snapshots.
- Exposes `all_types_iacs` / `all_types_mms` on `api.ships` and `api.pa_project_vessels`, `scope_col_codes` on `api.pa_project_vessels`, `api.ship_additional_types` view, `additionalTypes` on `api.ship_detail`, and `api.ship_additional_type_add` / `api.ship_additional_type_remove` RPCs.

## Safety & Breaking Changes
- Destructive change: drops obsolete `private.pa_scope_col(text)` and replaces `scope_col_code` with `scope_col_codes` on `api.pa_project_vessels` (per explicit no-backward-compatibility decision; all callers and tests updated in the same change).
- Manual ordering fix in `schema.sql`: added `DROP VIEW IF EXISTS api.pa_project_vessels;` prior to `DROP FUNCTION IF EXISTS pa_scope_col(text);` so PostgreSQL drops the dependent view before dropping the retired helper function.
- Approved: yes

allow-destructive: Retired single-type private.pa_scope_col(text), dead legacy private.evaluate_condition_clause(...), helper and replaced api.pa_project_vessels.scope_col_code with multi-type scope_col_codes array per explicit no-backward-compatibility decision; all callers and tests updated in the same commit.

## Rollback / Forward-Fix Strategy
- Forward-fix preferred: recreate `private.pa_scope_col(text)` and restore `scope_col_code` on `api.pa_project_vessels` in a follow-up migration if ever needed.
- No existing rows in `fleet.ship` are modified or dropped; `fleet.ship_additional_type` starts empty and can be dropped cleanly if rolling back before additional types are populated.
