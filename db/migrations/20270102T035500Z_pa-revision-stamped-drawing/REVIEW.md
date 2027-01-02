# Migration Review: 20270102T035500Z_pa-revision-stamped-drawing

## Summary
- Adds nullable `stamped_core_version_id`, `stamped_at`, and `stamped_by` columns to `pa.document_revision` with a unique constraint (`document_revision_stamped_version_uk`), a distinctness check (`document_revision_stamped_distinct_ck`), and a foreign key to `core.document_version (id)` so each drawing revision can hold both its original submitted file and its approved/stamped drawing PDF.
- Appends the stamped drawing metadata columns to `api.pa_document_revisions` via `CREATE OR REPLACE VIEW` (preserving existing column order).
- Adds `api.pa_revision_attach_stamped(p_revision_id, p_stamped_core_version_id, p_reason)` restricted to `int_surveyor`, `int_coordinator`, and `int_manager`.

## Rollback / Forward-Fix Strategy
- **Additive & non-destructive**: All new columns are nullable and existing rows remain valid without backfill.
- **Forward-fix preferred**: Adjust view or RPC definitions in a follow-up migration if needed.
- **Manual rollback if needed**: Drop `api.pa_revision_attach_stamped`, restore `api.pa_document_revisions` without the trailing stamped columns, and drop `stamped_core_version_id`, `stamped_at`, and `stamped_by` from `pa.document_revision`.
