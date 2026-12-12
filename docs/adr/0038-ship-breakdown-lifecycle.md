# ADR-0038: Ship Breakdown Structure Lifecycle, CMS/CHS Crediting, and ESP Condition Tracking

- **Status:** Accepted
- **Date:** 2026-12-11
- **Context:** Maritime Management System (MMS) — Fleet Technical Register & Survey Integration

## 1. Context & Problem Statement

A classification society's **ship breakdown structure** is the hierarchical register of physical spaces, hull structures, systems, machinery, and components on a vessel. At `a83a6c3`, MMS has read-only breakdown tables (`core.breakdown_template*`, `fleet.ship_breakdown*`) and foreign keys on `survey.checklist_entry`, but has several structural defects:

1. **Destructive cascades:** `survey.checklist_entry` and `survey.checklist_entry_particular` declare `ON DELETE CASCADE` on `ship_breakdown_node_id`, risking silent deletion of regulated survey evidence.
2. **Whole-tree revisioning:** `fleet.ship_breakdown` uses `revision` + `is_active`, which mints new node IDs on revision and fragments historical survey credits, checklist evidence, and findings.
3. **Weak typing & missing governance:** Free-text `node_type`, `category`, and `vessel_type`; integer IDs on domain entities (enumerable by external users); no cycle-check trigger, no optimistic concurrency (`row_version`), no `is_internal` redaction, and no append-only change log.
4. **Payload bloat:** `api.ship_detail()` embeds every breakdown node and particular inline.
5. **No operational linkage:** No template catalog admin, no instantiation/cloning, no Continuous Machinery/Hull Survey (CMS/CHS) item crediting, no ESP space condition tracking, and no finding-to-component linkage.

## 2. Decisions

1. **Single Living Breakdown per Ship (`fleet.ship_breakdown`):**
   - Exactly one `fleet.ship_breakdown` aggregate root per ship (`UNIQUE (ship_id)`), using UUIDv7 (`uuid default uuidv7()`).
   - Drop duplicate `fleet.ship.breakdown_template_id`; derive template metadata in `api.ships` via `fleet.ship_breakdown`.
   - Ship registration (`/ships/new`) remains uncluttered; breakdowns are instantiated or cloned from `/ships/:id/breakdown`.
2. **Node-Level Lifecycle (`active` / `removed`) & Stable UUIDv7 Identity:**
   - `fleet.ship_breakdown_node` and `fleet.ship_breakdown_node_particular` use `uuid default uuidv7()` and `row_version int not null default 1` with `private.stamp()` and `private.audit_capture()`.
   - Nodes are never hard-deleted (`ON DELETE RESTRICT` across `fleet` and `survey`); mistaken entries are marked `removed` with reason `entered_in_error`.
   - Equipment replacement (`api.ship_breakdown_node_replace`) atomically marks the old node `removed`, creates a new `active` node with `replaces_node_id`, re-parents active children, transfers open findings, suspends old survey items, and seeds new survey items.
   - Partial unique index `ship_breakdown_node_live_code_uk (ship_breakdown_id, code) WHERE status = 'active'` preserves historical codes while allowing replacements to reuse the operational code.
3. **Controlled Vocabularies & Immutable Published Templates (`core`):**
   - Introduce `core.breakdown_node_kind`, `core.space_type`, `core.breakdown_template_ship_type`, `core.breakdown_template_node_survey_item`, and `core.breakdown_change_reason`.
   - `core.breakdown_template` uses `status` (`draft` / `published` / `retired`); published templates are immutable via trigger.
   - `core.breakdown_template_node` supports optional `class_notation_id` linkage to `core.class_notation` and `instance_code_pattern` (e.g., `HOLD-{n}`, `DG-{n}`) for quantity expansion on instantiation.
   - Unreferenced draft templates, template nodes, particulars, and survey-item mappings may be safely deleted via `/admin/breakdown-templates`; referenced or published records are protected.
4. **Tree Integrity, Concurrency & Redaction:**
   - Before-insert/update trigger enforces acyclicity, active-parent invariant, same-ship invariant, and computes `depth`.
   - Optimistic concurrency uses the MMS standard `workflow_conflict` (`errcode = '40001'`).
   - Particulars carry `is_internal boolean not null default false`; `ext_user` RLS filters `is_internal = false`.
   - Append-only `fleet.ship_breakdown_event` records all structural and particular changes; `api.ship_breakdown_public_events` omits `internal_note` and uses `private.staff_display_name(uuid)`.
5. **Cross-Schema FK Discipline:**
   - Per `db/schemas.txt`, `fleet` is applied before `survey`. All FKs from `fleet.ship_breakdown_*` to `survey.job` are declared in `db/src/survey/main.sql` via `ALTER TABLE`.
6. **Lazy Tree API & Sister-Ship Cloning:**
   - Remove raw `breakdowns` / `breakdownNodes` / `breakdownParticulars` arrays from `api.ship_detail()` and replace with `breakdownSummary`.
   - Provide `api.ship_breakdown_tree` (per-level lazy load), `api.ship_breakdown_node_detail`, `api.ship_breakdown_search`, and `api.ship_breakdown_clone` (sister-ship cloning that blanks serial-number particulars).
7. **Continuous Survey (CMS/CHS) Crediting & ESP Conditions:**
   - `fleet.ship_breakdown_survey_item` tracks per-node continuous/periodic survey items (`last_credited_date`, `next_due_date`, `status`).
   - Crediting executes explicitly inside `api.survey_job_review` on `approve` (ADR-0029) for satisfactory `survey.checklist_entry` rows linked to a node.
   - `fleet.ship_breakdown_condition` (append-only) records space/structure coating condition and corrosion assessments; `private.ship_esp_advisories` emits non-blocking advisories for poor/uncoated ballast spaces or substantial corrosion.
   - `fleet.finding_comment` and `survey.finding_line` gain optional `ship_breakdown_node_id` (`ON DELETE RESTRICT`); `node_remove` blocks if open findings reference the node.

## 3. Authority Matrix

| Action | Roles (Min Grade) | Scope |
|---|---|---|
| `core.breakdown_template.manage` | `int_manager` (4+), `int_compliance` (2+), `int_sysadmin` (1+) | Global |
| `fleet.ship.breakdown.instantiate` | `int_surveyor` (2+), `int_coordinator` (2+), `int_manager` (4+) | Ship unit |
| `fleet.ship.breakdown.edit` | `int_surveyor` (2+), `int_coordinator` (2+), `int_manager` (4+) | Ship unit |
| `fleet.ship.breakdown.remove` | `int_manager` (4+), `int_compliance` (2+) | Ship unit |
| `fleet.ship.breakdown.condition.record` | `int_surveyor` (2+), `int_manager` (4+) | Ship unit |

## 4. Consequences

- Historical survey evidence, CMS credits, ESP coating records, and findings remain permanently anchored to stable UUIDv7 component nodes.
- Large vessels (500–2,000+ nodes) load fast via lazy tree pagination and lightweight `/ships/:id` summaries.
- Existing `apps/web/app/actions/ships.test.ts` fixtures targeting legacy integer breakdown columns are updated to the new UUIDv7 breakdown model.
