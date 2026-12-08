# ADR-0008: four authorization dimensions

- Status: accepted
- Date: 2026-10-30

## Context

A single role check cannot express who may do what, where, and with which qualification. The plan needs independent dimensions that can be evaluated and audited separately.

## Decision

Authorize on four dimensions:

1. **Capability role** — what the principal is allowed to do (e.g., `ext_user`, `int_viewer`, `int_surveyor`, `int_auditor`, `int_coordinator`, `int_manager`, `int_compliance`, `int_hr`, `int_finance`, `int_sysadmin`).
2. **Scope** — which organizational or location boundary the action applies to.
3. **Position** — the principal's appointed position and its authority (`iam.authority_rule`).
4. **Qualification** — the training, certification or delegation required for the specific action (`qual.staff_qualification`).

A request is allowed only when all checks pass. Note that `docs/security/authorization-matrix.md` and ADR-0026 expand these baseline four checks into the full 10-dimension authorization matrix (adding unit relationship, workflow state, ownership/assignment, step-up freshness, and segregation of duties). The BFF mints the active capability role; the database enforces scope, position, qualification, and SoD through policies and transition functions. Role switching changes only the active capability role, never the underlying grants.

## Consequences

- Policies are composable and each dimension can be tested in isolation.
- A missing dimension is a bug, not an implicit allow.
- Audit records must capture the role and the scope used for the decision.
