# Migration review: 20261216T015644Z_additive-checklist-composition

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP FUNCTION private.evaluate_item_applicability — ADR-0041 — replacing internal helper signature to add defaulted p_host_section_id parameter for composed checklist host-section condition evaluation
allow-destructive: DROP FUNCTION private.checklist_insert_entry_with_particulars — ADR-0041 — replacing internal helper signature to add defaulted p_source_template_code and p_scope_origin parameters for additive checklist provenance

## Rollback / forward-fix strategy

Forward-fix only: `core.checklist_section_include` is purely additive, `survey.checklist_entry.source_template_code` is nullable, and `scope_origin` defaults to `'primary'`. If a composition defect is found, deactivate offending `core.checklist_section_include` rows or publish a corrective template version via a follow-up migration.
