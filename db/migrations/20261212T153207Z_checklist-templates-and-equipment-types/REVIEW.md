# Migration review: 20261212T153207Z_checklist-templates-and-equipment-types

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP VIEW — ADR-0040 — Drops `api.ship_breakdown_nodes` and `api.breakdown_template_nodes` in `pre.sql` before inserting `equipment_type` columns in their view column lists (both views are recreated in `schema.sql`).
allow-destructive: ALTER TABLE DROP COLUMN / DROP INDEX / DROP CONSTRAINT — ADR-0040 — Replaces `core.checklist_item.breakdown_template_node_id` (and `checklist_item_tnode_id_ix`) with `target_space_type` / `target_equipment_type` decoupling checklist templates from breakdown template node IDs, and expands `checklist_item_condition_type_ck` to support `equipment_type`.
allow-destructive: DROP FUNCTION / CREATE OR REPLACE FUNCTION / REVOKE — ADR-0040 — Updates `private.*` and `api.*` signatures (`checklist_item_upsert`, `breakdown_template_node_upsert`, `ship_breakdown_node_add`, `ship_breakdown_node_update`, `ship_breakdown_search`, `private.evaluate_condition_clause`) to accept `equipment_type` / `target_space_type` / `target_equipment_type` and scalar ship attributes.

## Rollback / Forward-fix Strategy

Forward-fix: revert the `equipment_type` and `checklist_section_condition` schema changes and restore previous `api` / `private` RPC signatures in a follow-up migration.
