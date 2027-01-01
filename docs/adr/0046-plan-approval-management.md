# ADR-0046: Plan Approval Management, Pre-IMO Vessel Identity & Matrix-Only Qualification

- **Status**: Accepted
- **Date**: 2026-12-31
- **Supersedes**: None (retires coarse `plan.drawing.approve` action code and PAC job-report workflow upon delivery of PA letters)
- **Related**: ADR-0006, ADR-0008, ADR-0009, ADR-0017, ADR-0022, ADR-0023, ADR-0024, ADR-0026, ADR-0028, ADR-0029, ADR-0030, ADR-0032, ADR-0034, ADR-0036, ADR-0041, ADR-0045

## Context

Classification societies and Recognized Organizations (ROs) perform controlled **plan approval (design appraisal)** for newbuildings, major alterations, and transfers of class (TOCA) across single vessels and multi-hull sister-ship series. Under IMO RO Code (MSC.349(92) Appendix 2), IACS PR 29 (Definition of Date of "Contract for Construction"), and Flag Administration delegation instruments, plan approval requires:

1. **Project-level design, vessel-level decisions**: A drawing revision may cover a sister-ship series, while statutory authorization, rule basis, and approval status apply per vessel.
2. **Pre-IMO and non-IMO vessel identity**: Newbuildings undergo design appraisal before an IMO number is assigned (and sometimes before a flag is declared), and certain vessels (non-propelled, below scheme tonnage, non-trading yachts) operate outside the IMO scheme.
3. **RO Code Appendix 2 matrix-only qualification**: Qualification for plan approval must be checked against the exact `(discipline_row, ship_scope_column)` cell (`PA_2A`–`PA_2L`, `PA_CYBER` × `CONVENTIONAL`, `BULK_OIL`, `CHEM_GAS`, `PASSENGER`, `YACHT`, `OFFSHORE`) at level `Q` or `L` — never a coarse wildcard action code (`plan.drawing.approve`).
4. **Four-eyes formal letters**: Technical review culminates in controlled, immutable Plan Approval Letters (`PAL-YYYY-NNNNNN`) with per-revision, per-vessel dispositions, rule-basis snapshots, and Flag Administration authorization ledger records for statutory items.
5. **No backward compatibility**: MMS is a pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). Existing compatibility shims, legacy redirects, fallback payload readers, and inactive superseded catalog rows are deleted cleanly.

## Decisions

| ID | Decision |
| :--- | :--- |
| **D-1** | **New schema `pa`** in apply order `private, core, party, iam, audit_trail, auth, fleet, survey, qual, pa, api`. Tables in `pa` may FK into `core`, `party`, `iam`, `fleet`, `survey`, `qual`; no table outside `pa` gains an FK into `pa`. |
| **D-2** | **Project-oriented disciplines (`pa.project_discipline` + `pa.project_discipline_member`)**: Plan Approval is fully decoupled from `survey.job`. Each project owns one or more `pa.project_discipline` rows (`open`/`closed`) with `lead_user_id`, `reviewer_user_id`, and optional `participant`/`trainee` members. Deliverable = `pa.letter`. `'pac'` is retired from `survey.job` and the `/approvals` job stream. |
| **D-3** | **Vessel identity**: Newbuildings are `fleet.ship` rows with `status = 'under_construction'`. `imo_number` is nullable, unique when present, and validated by `private.is_valid_imo_number(imo_number)` CHECK. Construction identity (`builder_org_id`, `yard_hull_no`) is unique together and immutable once `status <> 'under_construction'`. In-service ships without IMO require `imo_exemption_code`. IMO is assigned once via `api.ship_assign_imo` (which clears any exemption). One display rule (`formatVesselIdentity` / `private.ship_identity_label`): `IMO <n>` → `Yard <builder>/<hull>` → official/registry number, always with class number. |
| **D-4** | **Pre-IMO statutory approval**: Statutory plan dispositions are permitted for any vessel with a declared `flag_code` (including pre-IMO hulls). `private.resolve_plan_authorization` and its ledger are reused unchanged; undeclared flag returns `flag_not_declared` and writes no ledger row. |
| **D-5** | **Documents & versions**: One `core.document` per `pa.document` (`entity_type = 'pa_document'`, `doc_type = 'drawings'`); each `pa.document_revision` links 1:1 to `core.document_version`. Issued letter PDFs use `entity_type = 'pa_letter'` (worker-only). |
| **D-6** | **Dispositions**: `approved`, `approved_with_comments`, `resubmit`, `noted`, `recommended` (statutory `review_and_recommend` only, addressed to the Administration), `withdrawn` (superseding a prior issued positive/`recommended` item). |
| **D-7** | **Four-eyes**: Preparer ≠ Signatory. Signatory must be the discipline's `reviewer_user_id` (not a `pa.project_discipline_member` participant/trainee) and hold `pa.letter.issue`. |
| **D-8** | **Matrix-only qualification**: `qual.staff_matrix_entry` is the single source of truth. Exact `(discipline_row, ship_scope_column)` cell at level `Q`/`L` is required for preparer, signatory, discipline lead, and discipline reviewer (and active monitoring not overdue/unsatisfactory). Level `T` is permitted only as participant. PA authority rules carry `requires_qualification = false`; `plan.drawing.approve` is deleted. |
| **D-9** | **Comment release**: Review comments remain internal (`draft`) until released to external parties by an issued `pa.letter`. |
| **D-10** | **IACS PR 29 rule basis**: `pa.construction_contract` records original contracts, vessel-addition amendments, and type changes. Exercised options must fall within 1 year of contract signing (`option_outside_series`). `fleet.ship.contract_date` must match `contract.signed_date`. Alteration drawings record alteration basis kind/date/rules edition. Rule basis + statutory dates are snapshotted per item on letter issue. |
| **D-11** | **Survey-attention handover**: `survey_attention` comments released by issued letters surface on newbuilding/attending survey jobs via `api.pa_survey_attention` and are verified via append-only `pa.survey_attention_verification` (no auto-CoC creation). |
| **D-12** | **Flag change invalidation**: Changing a vessel's `flag_code` invalidates prior statutory dispositions by derivation (`flag_changed` in `api.pa_document_vessel_status`). |
| **D-13** | **No silent identity defaults**: Drop column/RPC/BFF/UI defaults for `flag_code` (`'PA'`), `type_iacs` (`'BC'`), and `type_mms` (`'OC'`). `flag_code` is nullable only while `status = 'under_construction'`. |
| **D-14** | **Signatory personnel flag check**: Statutory letter items always pass the signatory (`checked_by`) as personnel to `private.resolve_plan_authorization`, mirroring statutory certificate posting. |
| **D-15** | **No backward compatibility**: Pre-production compatibility shims, legacy aliases, inactive superseded matrix rows (`PLAN_APP`, `MTS_REV`, `OTHER`, `CHE`, `MIL`), legacy `required_notation_id`, multi-recipient outbox fallbacks, and legacy redirects are deleted directly. |

## Consequences

- Clean separation between design appraisal (`pa.*`) and onboard survey reporting (`survey.*`).
- Eliminates silent `'PA'` / `'BC'` / `'OC'` defaults and invalid check-digit IMO literals across fixtures and tests.
- Enforces exact RO Code Appendix 2 competence per discipline and ship-type scope (including `MO` → `OFFSHORE`).
- Adds `api.pa_letter_issue` to `audit_trail.regulated_function` (16 → 17).
