# Migration Review: `20261218T101645Z_flag-delegation-matrix`

allow-destructive: Drops legacy unused tables core.flag_ro_agreement, core.flag_cert_authorization, and core.flag_survey_authorization (zero rows, unreferenced by runtime code) and replaces them with the ADR-0041 3-grid flag delegation authorization matrix (core.ro_delegation_instrument, core.flag_cert_matrix including conditional_auth, core.flag_survey_matrix, core.flag_plan_matrix, core.plan_approval_type, core.flag_convention_applicability) plus core.certificate_type.convention_code FK to core.maritime_convention.

## Checklist
- [x] Schema diff inspected and matches `db/src/`
- [x] Round-trip check (`db:plan`) passed cleanly
- [x] RLS enabled and policies/grants verified for all new tables and views
- [x] Audit trail triggers attached to all new governed tables
- [x] Four-eyes approval and fail-closed enforcement verified via pgTAP tests

## Rollback / Forward-Fix Strategy
- **Forward-fix (preferred):** All new tables, views, columns, and RPCs are additive with respect to operational fleet/survey data; any matrix logic or catalog adjustments can be deployed via a forward-fix migration without data loss.
- **Rollback:** Restore pre-migration database snapshot or drop the newly introduced ADR-0041 tables/columns (`core.flag_cert_matrix`, `core.flag_survey_matrix`, `core.flag_plan_matrix`, `core.plan_approval_type`, `core.ro_delegation_instrument`, `core.flag_convention_applicability`, `core.certificate_type.convention_code`, `fleet.flag_case_authorization`, `fleet.flag_authorization_evaluation`, `fleet.external_admin_certificate`) and recreate the legacy empty tables if required.
