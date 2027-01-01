# Migration Review: 20261231T140823Z_pa3-plan-approval-projects

Status: APPROVED
Reviewer: Engineering (ADR-0046 PA-3)

## Summary
Adds schema `pa` with `pa.ship_scope_map`, `pa.project_no_seq`, `pa.project`, `pa.project_party`, `pa.construction_contract`, `pa.project_vessel`, private plan-approval helpers (`private.pa_scope_col`, `private.qual_has_matrix_cell`, `private.pa_can_read_project`, `private.pa_assert_project_manage_access`), and PA-3 API views/RPCs (`api.pa_projects`, `api.pa_project_parties`, `api.pa_construction_contracts`, `api.pa_project_vessels`, `api.pa_project_*`, `api.pa_contract_*`, `api.pa_project_vessel_*`).

## Destructive Statements
allow-destructive: Pre-production prototype (ADR-0046 D-15, FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED); REVOKE ALL FROM PUBLIC on newly created PA-3 functions and schema bootstrap permissions.

## Rollback / Forward-Fix Strategy
Forward-fix or drop additive `pa` schema objects and PA-3 functions (`private.pa_*`, `api.pa_*`). Pre-production prototype DBs can be reset cleanly via `npm run db:reset -- --force`.
