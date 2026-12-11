# ADR-0037: Class Notation Catalogue, Lifecycle & Operational Governance

- **Status:** Accepted
- **Date:** 2026-12-10
- **Deciders:** Engineering, Classification & Technical Governance

## Context

Classification societies assign structured **class notations** to vessels to record construction supervision, main class, ship type, service area, and additional technical or survey arrangements (e.g., `★ 100A1, Bulk Carrier, Unrestricted, +LMC, UMS, IWS, Ice Class 1A`). Under IACS Procedural Requirements (PR1A, PR1B, PR1C, PR1D) and RO Code (MSC.349(92)), class notations are regulated operational records:

1. **Composed notation string** must be rendered deterministically from active assigned notations, their structured parameters, and group formatting rules (`core.notation_group_rendering`).
2. **Lifecycle events** (request, assignment, suspension, reinstatement, withdrawal, cancellation, parameter amendment, supersession) must be strictly governed, traceable, and immutable.
3. **Catalogue integrity** requires typed parameter definitions, normalized vessel-type applicability, compatibility rules (`requires`, `incompatible`, `recommended`), mandatory group cardinality, and links to required periodic class surveys and surveyor qualifications.
4. **External visibility** must be strictly scoped: shipowners and managers (`ext_user`) may see active/suspended/withdrawn notations and public lifecycle events for their own vessels, but must never see internal remarks, draft requests, or cancelled requests.

The initial schema had placeholder tables (`core.class_notation`, `fleet.ship_class_notation`) with denormalized columns, overwritable dates, no lifecycle RPCs, no event log, no compatibility enforcement, and no survey/certificate integration.

## Decision

### 1. Catalogue Hardening (`core` schema)
- **Drop `core.notation_status_enum`** and replace with `text` + explicit `CHECK` constraint (`requested`, `active`, `suspended`, `withdrawn`, `cancelled`).
- **Clean `core.compatibility_type_enum`** to `('requires', 'incompatible', 'recommended')`; supersession is modeled solely via `core.class_notation.superseded_by`.
- **Extend `core.class_status`** with `suspends_notations boolean not null default false` (`'S'` and `'W'` = `true`, `'V'` = `false`).
- **Normalize `core.class_notation`**:
  - Make `group_id` `NOT NULL`.
  - Drop `allowed_parameters jsonb` and `applicable_ship_types text[]`.
  - Add `rule_reference`, `rule_edition`, `requires_design_review`, `requires_assignment_survey`, `required_qualification_code`, audit stamps (`created_by`, `updated_by`), and `row_version`.
  - Add normalized child tables:
    - `core.class_notation_parameter` (typed parameter definitions referencing `core.data_type_enum`, regex/range/selection constraints, default values, required flag, display order).
    - `core.class_notation_ship_type` (composite PK `(notation_id, vessel_type_code)` referencing `core.vessel_type_mms`).
    - `core.class_notation_survey_requirement` (links notations to `core.survey_audit_catalog` with periodicity and assignment-prerequisite flag).
    - `core.notation_status_reason` (controlled reason vocabulary for `suspend`, `withdraw`, `reinstate`, `cancel`, `amend`, `supersede`).

### 2. Ship Notation Lifecycle & Append-Only Event Log (`fleet` schema)
- **5-State Machine (`fleet.ship_class_notation.status`):**
  - `requested` → `active` (assign) | `cancelled` (cancel)
  - `active` → `suspended` (suspend) | `withdrawn` (withdraw)
  - `suspended` → `active` (reinstate) | `withdrawn` (withdraw)
  - `withdrawn` and `cancelled` are terminal.
- **No overwritable status dates** on `fleet.ship_class_notation`: keep only `assigned_date` and `effective_date` on the current-state row; record every transition in append-only `fleet.ship_class_notation_event` (protected by `BEFORE UPDATE OR DELETE` trigger raising `immutable_ledger_row`).
- **Single-society MMS catalogue & no duplicated `group_id` or `resolved_notation`**: `core.class_notation` and `core.notation_group_rendering` are single-society (MMS-only), `fleet.ship_class_notation` derives `group_id` from `core.class_notation`, and `resolved_notation` is rendered dynamically via `private.render_notation_token(...)` and `private.compose_ship_class_string(ship_id)`. Unreferenced catalogue notations and group rendering rules can be safely deleted (`api.class_notation_delete`, `api.notation_group_rendering_delete`), while referenced records are blocked with `23503`.
- **Derived Effective Status (OD-1):** When `fleet.ship.class_status` has `core.class_status.suspends_notations = true`, `api.ship_class_notations.effective_status` derives `'suspended_by_class'` for active notations without mutating individual notation rows; when class is reinstated, notations automatically resume `'active'`.
- **Group Cardinality & Compatibility Validation:**
  - `max_notations` per `(ship_id, group_id)` enforced on active/requested assignments.
  - `incompatible` rules block conflicting active notations; `requires` rules block assignment without prerequisites and block withdrawal of a prerequisite while dependents remain active.
  - `min_notations` mandatory-group gaps are surfaced as non-blocking completeness warnings in `api.ship_detail()` and preview helpers.
- **4-Eyes Separation of Duties & Optimistic Concurrency (OD-5):**
  - `api.ship_notation_assign` rejects self-approval (`private.uid() = created_by` → `four_eyes_violation`, `42501`), ensuring the requesting surveyor/coordinator cannot unilaterally assign the notation.
  - All mutating lifecycle RPCs accept `p_expected_row_version` and raise `workflow_conflict` (`40001`) on mismatch.
  - All lifecycle mutations emit regulated `audit_trail.event` records (`fleet.ship_notation.*`) and update `fleet.certificate.notation_reissue_required = true` on active Classification (`cert_code = 'CL'`) certificates for the vessel.

### 3. Survey, Certificate & Qualification Integration
- `fleet.survey_audit.ship_class_notation_id` links notation-driven periodic surveys to the originating ship notation. Assigning a notation auto-schedules missing periodic `core.class_notation_survey_requirement` items; withdrawing a notation deactivates its linked pending survey schedules.
- `fleet.certificate` gains `class_notation_text` (snapshot of composed notation string at issue) and `notation_reissue_required` (flagged automatically whenever active notations change or are amended).
- `api.notation_suspension_candidates` surfaces active ship notations whose linked periodic surveys are overdue or whose linked conditions of class (`fleet.finding_comment`) are overdue.
- `core.class_notation.required_qualification_code` gates assignment/surveyor eligibility via `private.assert_job_assignee_eligible` and `api.ship_notation_assign`.
- `api.ship_notation_bulk_transfer` supports Transfer of Class (ToC) by atomically requesting a validated set of notations for a vessel.

### 4. Security & RLS
- All writes go strictly through `SECURITY DEFINER` RPCs in `api.*` enforcing `private.assert_role_in(...)`, `private.assert_authority(...)`, and `private.assert_ship_in_scope(...)`.
- `ext_user` RLS on `fleet.ship_class_notation` hides `requested` and `cancelled` rows and scopes strictly to active `fleet.ship_party` organizations.
- `api.ship_class_notation_public_events` exposes a redacted event stream (omitting `internal_note`) for external users and certificate annexes.

## Consequences

- **Positive:** Full regulatory traceability, deterministic class string rendering, zero stale denormalized notation strings, 4-eyes governance, automated survey scheduling, and certificate reissue tracking.
- **Trade-offs:** Pre-production drop of `core.notation_status_enum` and obsolete columns on `core.class_notation` / `fleet.ship_class_notation` requires a single clean forward migration (`db/migrations/..._class-notation-lifecycle`).
