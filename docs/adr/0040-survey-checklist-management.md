# ADR-0040: Survey Checklist Catalogue Versioning, Applicability Engine, Field Execution, and Evidence Pipeline

- **Status:** Accepted
- **Date:** 2026-12-12
- **Context:** Maritime Management System (MMS) — Survey Checklist Authoring, Ship-Specific Applicability, Field Execution, Report Completeness & Evidence
- **Amends:** ADR-0039 (replaces mutable template-level checklist editing with immutable `core.checklist_template_version` records; replaces hardcoded result-code checks with data-driven `core.checklist_result` outcome semantics; extends `survey.checklist_entry` in place with snapshot fields, remarks, ad-hoc & imported items, finding links, and evidence attachments)

## 1. Context & Problem Statement

ADR-0039 introduced `survey.job_report` and initial breakdown-aware checklist generation (`api.job_survey_line_initialize`), leaving several RO-governance, data-integrity, and field-usability gaps in the checklist subsystem:

1. **Mutable checklist catalogue & missing audit trail:** `core.checklist_template` has no versioned snapshot table, no immutability trigger on published templates, and no `audit_capture` triggers on `core.checklist_section`, `core.checklist_item`, `core.checklist_item_particular`, or `core.checklist_result`. Editing or deleting a section/item mutates or orphans active and historical reports.
2. **Ambiguous ownership & fragile referential integrity:** `core.checklist_section` has dual nullable owners (`survey_catalog_id`, `report_template_code`) with no check constraint; `core.checklist_item.referenced_item_id` uses `ON DELETE CASCADE`; `is_active` is nullable; and uniqueness constraints on section/item codes are missing.
3. **Hardcoded outcome semantics:** `core.checklist_result` only stores `(code, description)`. As a result, `private.credit_ship_breakdown_items_for_job` hardcodes `ce.result in ('X', 'R', 'S', 'C')` (including `'S'` and `'C'`, which are not even seeded in `core.checklist_result`), and `private.report_completeness_issues` cannot enforce mandatory remarks, N/A justifications, or deficiency-to-finding linkage.
4. **Live-joined report snapshots & missing optimistic locking:** `private.report_build_snapshot` joins `core.checklist_item` and `core.checklist_section` live, and `survey.checklist_entry` lacks item text snapshots, `row_version`, `updated_at`/`updated_by`, typed `remark` / `not_applicable_reason` / `finding_line_id` columns, and a uniqueness constraint per `(survey_line_id, item_id, ship_breakdown_node_id)`.
5. **Limited applicability filtering:** `core.checklist_item` only supports `required_notation_id` and `breakdown_template_node_id`, lacking structured ship-particular rules (`vessel_type_iacs`, `vessel_type_mms`, gross tonnage, length, keel-laid date, flag, space type) required by IACS URs and statutory conventions.
6. **Blocked multi-file checklist evidence:** `core.upload.entity_type` only permits `('survey_request', 'survey_job')` and `core.document_logical_uk` enforces `unique (entity_type, entity_id, doc_type)`, preventing multiple photo/document attachments per checklist entry.
7. **Incomplete field execution & admin UX:** `ChecklistsPanel` reads only `surveyLines[0]`, lacks particulars/remarks/finding-link UI and previous-survey measurement comparison, and `admin/checklist-templates` silently swallows API errors.

## 2. Decisions

### 2.1 Confirmed Product & Governance Decisions
- **OD-1 — Template publishing (self-publish permitted):** Any authorized `core.checklist_template.manage` user (`int_compliance` / `int_manager`) may publish a `draft` checklist template version, including their own draft. `created_by`, `published_by`, `published_at`, and `change_summary` are recorded and captured in `audit_trail` for full RO traceability.
- **OD-2 — Trainee recording rights:** Job participants with `is_trainee = true` may enter and update checklist results, particulars, remarks, and evidence while the job report is in `draft` (the lead surveyor retains final responsibility and countersign/review gates remain enforced under ADR-0039). Participants with `is_monitor = true` remain strictly read-only.
- **OD-3 — Three-tier occasional & non-periodical survey checklist model:**
  1. **Tier 1 (Dedicated versioned templates):** Standard occasional surveys (e.g., Change of Flag `OCC-COF`, Transfer of Class `OCC-TOCA`, Damage / Repair `OCC-DMG`, Lay-up `OCC-LAYUP`, Reactivation `OCC-REACT`) are catalogued in `core.survey_audit_catalog` (`is_periodical = false`) with their own `core.checklist_template` and `core.checklist_template_version`. Flag-specific national items (such as Change of Flag receiving-flag requirements) are layered via `core.checklist_item_condition` (`condition_type = 'flag_code'`), with an optional `p_target_flag_code` override on `job_survey_line_initialize` (recorded in `survey.job_checklist.applicability_snapshot`) so the checklist evaluates against the *incoming* flag before `fleet.ship.flag_code` changes on release.
  2. **Tier 2 (Manual template pick & catalogue item import):** On generic or hybrid occasional `survey_line` rows (e.g., grounding damage requiring base `OCC-DMG` plus rudder/bottom items), surveyors can explicitly initialize any published template and/or import individual published sections/items via `api.job_checklist_import_catalog_items` while preserving structured `item_id`, `reg_reference`, particulars, and `ship_breakdown_node_id`.
  3. **Tier 3 (Optional ad-hoc entries):** For genuinely vessel-specific one-off items (e.g., Plan Approval conditions or Flag Administration special instructions), surveyors may add `is_ad_hoc = true` entries (`item_id = null`, non-empty `item_content`, optional `ship_breakdown_node_id` and `reg_reference`) grouped under an *"Additional / Ad-Hoc Items"* section. Ad-hoc entries participate in `report_content_hash`, `report_build_snapshot`, completeness checks, and evidence attachments.
- **OD-4 — In-place evolution of execution tables (`bigint` PKs preserved):** `survey.checklist_entry` and `survey.checklist_entry_particular` are evolved in place (preserving their `bigint generated always as identity` primary keys) rather than destructively rebuilt as `uuid` tables. New aggregates (`core.checklist_template_version`, `survey.job_checklist`, `survey.checklist_entry_evidence`) use UUIDv7 primary keys per ADR-0034.

### 2.2 Data-Driven Outcome Semantics (`core.checklist_result`)
Extend `core.checklist_result` with explicit semantic columns so completeness gates, UI badges, and breakdown crediting are fully data-driven:

| `code` | `outcome` | `requires_remark` | `requires_finding` | `credits_breakdown_item` | Meaning |
|---|---|---|---|---|---|
| `N` | `not_examined` | `false` | `false` | `false` | Not inspected (blocks submission on mandatory applicable items) |
| `PI` | `not_examined` | `true` | `false` | `false` | Partially inspected (requires remark; blocks submission unless resolved/justified) |
| `X` | `satisfactory` | `false` | `false` | `true` | Inspected and found in order |
| `R` | `satisfactory` | `true` | `false` | `true` | Repaired — requires narrative remark; credits breakdown item without requiring an open deficiency |
| `D` | `deficient` | `true` | `true` | `false` | Damaged / deficient — requires remark and linked `finding_line_id` |
| `NA` | `not_applicable` | `true` | `false` | `false` | Not applicable — requires `not_applicable_reason` |
| `NS` | `not_applicable` | `false` | `false` | `false` | Not requested / not fitted |
| `OS` | `not_applicable` | `true` | `false` | `false` | Out of service — requires reason/remark |

- Refactor `private.credit_ship_breakdown_items_for_job` to join `core.checklist_result cr on cr.code = ce.result and cr.credits_breakdown_item is true`, eliminating the hardcoded `('X', 'R', 'S', 'C')` bug.
- Add `audit_capture` triggers to `core.checklist_result`, `core.checklist_template`, `core.checklist_template_version`, `core.checklist_section`, `core.checklist_item`, `core.checklist_item_particular`, and `core.checklist_item_condition`.

### 2.3 Immutable Template Versioning (`core.checklist_template_version`)
- Introduce `core.checklist_template_version` (`id uuid default uuidv7() primary key`, `checklist_template_code varchar(10) not null references core.checklist_template(code) on delete cascade`, `version_number integer not null check (version_number >= 1)`, `status varchar(20) not null default 'draft' check (status in ('draft', 'published', 'retired'))`, `effective_from date`, `change_summary text`, `created_by uuid`, `created_at timestamptz not null default now()`, `published_by uuid`, `published_at timestamptz`, `retired_by uuid`, `retired_at timestamptz`, `row_version integer not null default 1`).
- Partial unique indexes enforce at most **one `draft`** and at most **one `published`** version per `checklist_template_code`, plus `unique (checklist_template_code, version_number)`.
- Link `core.checklist_section` to `template_version_id uuid not null references core.checklist_template_version(id) on delete cascade` (replacing the ambiguous dual nullable `survey_catalog_id` / `report_template_code` ownership). Enforce `is_active boolean not null default true`, `unique (template_version_id, code)`, `unique (template_version_id, section_number)`, and on `core.checklist_item` enforce `section_id not null`, `is_active boolean not null default true`, partial unique `(section_id, code) where code is not null`, and change `referenced_item_id` FK from `on delete cascade` to `on delete set null`.
- Enforce immutability via `BEFORE INSERT OR UPDATE OR DELETE` triggers on `core.checklist_section`, `core.checklist_item`, `core.checklist_item_particular`, and `core.checklist_item_condition` whenever the parent `checklist_template_version.status <> 'draft'`.
- Lifecycle RPCs (requiring `core.checklist_template.manage`, non-break-glass):
  - `api.checklist_template_version_clone(p_source_version_id uuid, p_change_summary text default null)` — deep-copies sections, items, particulars, and conditions into a new `draft` version (`version_number + 1`).
  - `api.checklist_template_version_publish(p_version_id uuid, p_effective_from date default current_date, p_change_summary text default null)` — validates non-empty active sections/items, unique codes, valid particulars, retires any currently `published` version for the same template, and marks the target version `published` (self-publish allowed per OD-1).
  - `api.checklist_template_version_retire(p_version_id uuid)` — marks a `published` version `retired`.

### 2.4 Ship-Specific Applicability Rules (`core.checklist_item_condition`)
- Introduce `core.checklist_item_condition` (`id integer generated always as identity primary key`, `checklist_item_id integer not null references core.checklist_item(id) on delete cascade`, `condition_type varchar(40) not null`, `condition_operator varchar(10) not null default 'eq'`, `condition_value text not null`, `condition_group integer not null default 1`).
- Supported `condition_type` values evaluated against `fleet.ship`, active `fleet.ship_class_notation`, and `fleet.ship_breakdown_node`:
  - `vessel_type_iacs` (`fleet.ship.type_iacs` — critical for IACS UR Z10.x / ESP)
  - `vessel_type_mms` (`fleet.ship.type_mms`)
  - `gt_gte`, `gt_lt` (`fleet.ship.gross_tonnage`)
  - `length_gte`, `length_lt` (`coalesce(fleet.ship.length, fleet.ship.length_bp, fleet.ship.length_oa)`)
  - `keel_laid_on_or_after`, `keel_laid_before` (`fleet.ship.keel_laid_date`)
  - `flag_code` (`coalesce(p_target_flag_code, fleet.ship.flag_code)`)
  - `notation_code` (active `fleet.ship_class_notation` joined to `core.class_notation.code`)
  - `space_type` (active `fleet.ship_breakdown_node` with matching `space_type_code`)
- Conditions in the same `condition_group` are ANDed; multiple groups are ORed.
- `private.evaluate_item_applicability(p_item_id integer, p_ship_id uuid, p_target_flag_code text default null)` returns `(is_applicable boolean, reason text)`.

### 2.5 Execution Model, Snapshot Isolation & `scopeRemove` Safety
- **Header (`survey.job_checklist`):** One row per `(job_id, survey_line_id)` recording `id uuid default uuidv7() primary key`, `job_id`, `survey_line_id`, `template_version_id` (nullable for ad-hoc-only lines), `template_code`, `template_version_number`, `target_flag_code`, `applicability_snapshot jsonb` (ship particulars captured at generation time), `generated_by`, `generated_at`.
- **In-place columns on `survey.checklist_entry`:**
  - `job_checklist_id uuid references survey.job_checklist(id) on delete cascade`
  - `is_ad_hoc boolean not null default false` (with `check ((is_ad_hoc and item_id is null and nullif(btrim(item_content), '') is not null) or (not is_ad_hoc))`)
  - Snapshot fields: `section_code varchar(50)`, `section_number varchar(20)`, `section_title text`, `item_code varchar(100)`, `item_content text`, `reg_reference text`, `is_mandatory boolean not null default true`, `sort_order integer not null default 0`
  - Applicability & outcome fields: `is_applicable boolean not null default true`, `applicable_reason text`, `remark text`, `not_applicable_reason text`, `finding_line_id uuid references survey.finding_line(id) on delete set null`
  - Concurrency & audit fields: `row_version integer not null default 1`, `updated_at timestamptz not null default now()`, `updated_by uuid references iam.app_user(id)`
  - Partial unique index on `(survey_line_id, item_id, coalesce(ship_breakdown_node_id, '00000000-0000-0000-0000-000000000000'::uuid)) where item_id is not null`.
- **In-place columns on `survey.checklist_entry_particular`:**
  - Optional numeric bounds `min_value numeric`, `max_value numeric` (non-blocking out-of-range advisory in UI), `row_version integer not null default 1`, `updated_at timestamptz not null default now()`, `updated_by uuid references iam.app_user(id)`.
  - Server-side validation of `attr_result` against `data_type` (`integer`, `numeric`, `boolean`, `date`, `select`, `text`) and `selection_options`.
- **Best-effort auto-generation & `scopeRemove` guard:**
  - `api.job_report_survey_line_upsert` accepts optional `p_auto_init_checklist boolean default false` (used by the Scope Add UI) to best-effort instantiate the published template when one exists, never failing `scopeAdd` when no template exists.
  - Keep `survey_line_id` FK `ON DELETE CASCADE` for clean draft cleanup, and enforce the safety rule inside `api.job_report_survey_line_remove`: allow deletion while the report is in `draft` if all entries on that line are still unanswered (`result = 'N'`, no remarks, no filled particulars, no evidence); raise `survey_line_has_recorded_checklist_data` otherwise.
- **Completeness gates (`private.report_completeness_issues`):**
  - Block submission when:
    1. Any mandatory applicable entry (`is_applicable and is_mandatory`) has an outcome of `not_examined` (`'N'` or `'PI'`).
    2. Any entry whose `core.checklist_result.requires_remark` is `true` lacks both `remark` and `not_applicable_reason`.
    3. Any entry whose `core.checklist_result.requires_finding` is `true` (`'D'`) lacks a linked `finding_line_id`.
    4. Any answered (`outcome not in ('not_examined', 'not_applicable')`) entry has an empty `is_required = true` particular.
- **Snapshot & Hash (`private.report_content_hash` / `private.report_build_snapshot`):** Read section/item labels from the snapshotted columns on `survey.checklist_entry` (falling back to catalogue only for legacy pre-migration rows) and include `templateVersionNumber`, `isAdHoc`, `remark`, `notApplicableReason`, `findingLineId`, and `evidenceCount`.

### 2.6 Evidence Attachments (`survey.checklist_entry_evidence`)
- Introduce `survey.checklist_entry_evidence` (`id uuid default uuidv7() primary key`, `job_id uuid not null`, `checklist_entry_id bigint not null references survey.checklist_entry(id) on delete cascade`, `document_id uuid not null references core.document(id) on delete restrict`, `caption text`, `sort_order integer not null default 0`, `uploaded_by uuid not null references iam.app_user(id)`, `uploaded_at timestamptz not null default now()`, `unique (checklist_entry_id, document_id)`).
- Reuse the existing `survey_job` upload, quarantine, and malware-scan pipeline (`entity_type = 'survey_job'`, `entity_id = job_id`, with unique `doc_type` values such as `checklist_evidence_<id>` for dedicated photos or linking any existing clean job document). This preserves `core.document_logical_uk` (`ON CONFLICT` atomicity) and allows a single job document (e.g., an ultrasonic thickness report) to serve as evidence for multiple checklist entries without re-uploading.
- RLS and attach/remove guards match job report visibility (lead surveyor, assigned surveyors including `is_trainee`, reviewer, compliance; read-only for `is_monitor`; write-locked outside `draft`).


### 2.7 Completion Stages (`before_approval` vs. `after_approval`) & Multi-Job Split Checklists
- **Completion stages:** `core.checklist_item` and `survey.checklist_entry` carry `completion_stage varchar(20) not null default 'before_approval' check (completion_stage in ('before_approval', 'after_approval'))`.
  - `private.report_completeness_issues` only blocks submission for unexamined mandatory applicable items with `completion_stage = 'before_approval'` (and only when `survey_line.execution_status <> 'partial'`).
  - `private.report_content_hash` hashes `before_approval` entries so post-approval completion of `after_approval` items via `api.job_checklist_post_approval_update` never invalidates the frozen approval hash while still being fully audited in `audit_trail`.
- **Multi-job part-held / continued periodical surveys:** Multiple jobs across different ports and offices may link `survey.survey_line` rows to the same `fleet.survey_audit` (`survey_audit_id`).
  - `survey.checklist_entry` records `completed_by`, `completed_at`, and `carried_from_job_id` (port and office are derived from `coalesce(carried_from_job_id, job_id)` rather than duplicated).
  - On `partial` survey lines, unexamined (`'N'`) items do not block report submission; examined items still require valid remarks, findings, and particulars.
  - When a subsequent job initializes a `survey_line` for the same `survey_audit_id`, `api.job_survey_line_initialize` pins to the prior released job's `template_version_id` and carries forward completed (`satisfactory` / `not_applicable`) items (plus their filled particulars, `completed_by`, `completed_at`, and `carried_from_job_id`). Once a line is marked `completed`, every mandatory applicable `before_approval` item must be satisfied (either completed in the current job or carried forward).

## 3. Phased Delivery Plan

1. **Phase 0 (This ADR):** Lock down schema, governance, and open decisions (`docs/adr/0040-survey-checklist-management.md`).
2. **Phase 1 — Catalogue Versioning, Outcome Semantics & Audit:** `core.checklist_result` columns + `credit_ship_breakdown_items_for_job` fix, `core.checklist_template_version`, `core.checklist_item_condition`, immutability & `audit_capture` triggers, template lifecycle RPCs, and seed updates (including starter `OCC-COF` Change of Flag template).
3. **Phase 2 — Execution Model, Applicability Engine & Completeness Gates:** `survey.job_checklist`, in-place `survey.checklist_entry` / `survey.checklist_entry_particular` upgrades, `private.evaluate_item_applicability`, Tier 2 catalogue import & Tier 3 ad-hoc entry RPCs, batch update & create-finding RPCs, `scopeRemove` guard, trainee edit rights, previous-survey particulars query, and `report_completeness_issues` / `report_content_hash` / `report_build_snapshot` updates.
4. **Phase 3 — Evidence Pipeline:** `survey.checklist_entry_evidence` linking checklist entries to clean `survey_job` documents, attach/remove RPCs, RLS & draft-lock enforcement.
5. **Phase 4 — Field Surveyor & Compliance Admin UI:** Per-survey-line switcher, progress counters & quick filters, inline particulars with previous-survey measurement comparison, one-click `D` → Finding creation, Tier 2/3 catalogue import & ad-hoc item creation, inline evidence gallery, and versioned `/admin/checklist-templates` editor with error surfacing and "Test against a Ship" applicability preview.
6. **Phase 5 — Completion Stages & Multi-Job Split Checklists:** `completion_stage` (`before_approval` | `after_approval`), `api.job_checklist_post_approval_update`, per-item provenance (`completed_by`, `completed_at`, `carried_from_job_id`), `partial` survey-line completeness relaxation, template version pinning, and cross-job/cross-office carry-forward on shared `survey_audit_id`.
