# Migration review: 20261229T005213Z_checklist-default-post-onboard

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None.

## Rollback / forward-fix strategy

Forward-fix by altering the column defaults on `core.checklist_section.default_completion_stage`, `core.checklist_item.completion_stage`, and `survey.checklist_entry.completion_stage` back to `'before_approval'`, restoring the default parameters in `api.checklist_section_upsert`, `api.checklist_item_upsert`, and `private.checklist_insert_entry_with_particulars`, and running an idempotent `post.sql` update if needed. Existing `survey.checklist_entry` records are not modified by this migration.
