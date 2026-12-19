# ADR-0041: Flag Delegation 3-Grid Authorization Matrix & IMO Ratification Guardrails

## Status
Accepted (Native 3-Grid Authorization Matrix)

## Context
Recognized Organizations (ROs) act on behalf of Flag Administrations under formal RO Agreements whose appendices specify authorization across three operational dimensions:
1. **Certificates** (`core.certificate_type`, with `convention_code` FK to `core.maritime_convention`) — which document is issued (`CONVENTION_CERT`, `SOC`, `NATIONAL_CERT`, `EXEMPTION_CERT`, or `SURVEY_RECOMMENDATION`) and what actions are delegated (`full_term`, `short_term`, `conditional`, `endorse`, `extend`, `exemption`).
2. **Surveys & Audits** (`core.survey_audit_catalog`) — which statutory surveys/audits the RO is authorized to perform (`full`, `case_by_case`, `none`).
3. **Drawings & Plan Approval** (`core.plan_approval_type`, optionally linked to `core.certificate_type`) — which statutory or national plans/manuals the RO may approve (`full_approval`, `review_and_recommend`, `case_by_case`, `none`).

## Decision
1. **One Flag Agreement Header (`core.ro_delegation_instrument`)** per Flag revision with a single four-eyes Submit → Approve workflow covering all three grids. Creating a new draft with `supersedes_id` automatically clones all three matrices.
2. **Three Native Matrix Tables:**
   - `core.flag_cert_matrix` (FK `core.certificate_type`; columns `full_term_auth`, `short_term_auth`, `conditional_auth`, `endorse_auth`, `extend_auth`, `exemption_auth`)
   - `core.flag_survey_matrix` (FK `core.survey_audit_catalog`)
   - `core.flag_plan_matrix` (FK `core.plan_approval_type`, with nullable `certificate_type_code` FK to `core.certificate_type`)
3. **Flag-Specific National Items:**
   - `core.certificate_type`, `core.survey_audit_catalog`, and `core.plan_approval_type` carry a nullable `flag_code` FK (`references core.flag(code)`). Rows with `flag_code IS NULL` are shared international catalog items; rows with a `flag_code` are scoped strictly to that Flag Administration.
   - Draft RO Agreements support adding flag-specific national rows directly at the bottom of each grid via `api.flag_national_cert_add`, `api.flag_national_survey_add`, and `api.flag_national_plan_add`, and matrix upsert RPCs enforce cross-flag isolation.
4. **Silent IMO Ratification Guardrails (`core.flag_convention_applicability`):** Pre-seeded from IMO GISIS Status of Treaties (199 flags, 22 IMO instruments across 23 `core.maritime_convention` entries). Automatically blocks `CONVENTION_CERT` on `non_party`/`denounced` flags (directing admins to configure `SOC`) and drives per-protocol HSSC eligibility (`private.is_cert_hssc_eligible`).
5. **Fail-Closed Enforcement & Auditability:**
   - Resolvers (`private.resolve_certificate_issuance_policy`, `private.resolve_survey_authorization`, `private.resolve_plan_authorization`) fail closed when no active instrument or matrix entry exists, enforce vessel case-by-case letters (`fleet.flag_case_authorization`), verify independent personnel authorization (`qual.flag_authorization`), and queue `admin_only` items into `fleet.external_admin_certificate`.
   - Every operational decision is recorded in the immutable ledger `fleet.flag_authorization_evaluation`.
6. **Separation of Policy Administration vs. Operational Queues:**
   - **`/admin/flag-delegations`** governs Flag Policy: RO Agreements, the 3-Grid Authorization Matrix, Live Preview & Audit, and IMO Ratifications.
   - **`/flag-operations`** handles per-vessel runtime queues: Case-by-Case Flag Authorization letters (`fleet.flag_case_authorization`) and the Flag Administration-Issued Certificate Queue (`fleet.external_admin_certificate`).

## Consequences
- Superseded legacy tables (`core.flag_ro_agreement`, `core.flag_cert_authorization`, `core.flag_survey_authorization`) and earlier capability/clause/policy tables (`core.ro_capability`, `core.ro_delegation_clause`, `core.ro_delegation_condition`, `core.flag_certificate_issuance_policy`, `core.certificate_issuance_route`) are removed so the 3-grid matrix is the single source of truth.
- Adding a new Flag Administration or national statutory requirement requires no schema or code changes—compliance staff author draft revisions and four-eyes approve them directly in the UI.
