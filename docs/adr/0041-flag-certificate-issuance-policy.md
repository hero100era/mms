# ADR-0041: Flag Delegation 3-Grid Authorization Matrix & IMO Ratification Guardrails

## Status
Accepted (Refactored to Native 3-Grid Authorization Matrix)

## Context
Recognized Organizations (ROs) act on behalf of Flag Administrations under formal RO Agreements whose appendices specify authorization across three operational dimensions:
1. **Certificates** (`core.certificate_type`) — which document is issued (`CONVENTION_CERT`, `SOC`, `NATIONAL_CERT`, `EXEMPTION_CERT`, or `SURVEY_RECOMMENDATION`) and what actions are delegated (`full_term`, `short_term`, `endorse`, `extend`, `exemption`).
2. **Surveys & Audits** (`core.survey_audit_catalog`) — which statutory surveys/audits the RO is authorized to perform (`full`, `case_by_case`, `none`).
3. **Drawings & Plan Approval** (`core.plan_approval_type`, linked to `core.certificate_type`) — which statutory plans/manuals the RO may approve (`full_approval`, `review_and_recommend`, `case_by_case`, `none`).

## Decision
1. **One Flag Agreement Header (`core.ro_delegation_instrument`)** per Flag revision with a single four-eyes Submit → Approve workflow covering all three grids. Creating a new draft with `supersedes_id` automatically clones all three matrices.
2. **Three Native Matrix Tables:**
   - `core.flag_cert_matrix` (FK `core.certificate_type`)
   - `core.flag_survey_matrix` (FK `core.survey_audit_catalog`)
   - `core.flag_plan_matrix` (FK `core.plan_approval_type` → FK `core.certificate_type`)
3. **Silent IMO Ratification Guardrails (`core.flag_convention_applicability`):** Pre-seeded from IMO GISIS Status of Treaties (199 flags, 22 IMO instruments). Automatically blocks `CONVENTION_CERT` on `non_party`/`denounced` flags (directing admins to configure `SOC`) and drives per-protocol HSSC eligibility (`private.is_cert_hssc_eligible`).
4. **Fail-Closed Enforcement & Auditability:**
   - Resolvers (`private.resolve_certificate_issuance_policy`, `private.resolve_survey_authorization`, `private.resolve_plan_authorization`) fail closed when no active instrument or matrix entry exists, enforce vessel case-by-case letters (`fleet.flag_case_authorization`), verify independent personnel authorization (`qual.flag_authorization`), and queue `admin_only` items into `fleet.external_admin_certificate`.
   - Every operational decision is recorded in the immutable ledger `fleet.flag_authorization_evaluation`.
