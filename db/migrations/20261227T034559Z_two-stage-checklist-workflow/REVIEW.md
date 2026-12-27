# Migration review: 20261227T034559Z_two-stage-checklist-workflow

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary

Implements the unified two-stage checklist workflow and template section defaults:
- Adds `default_completion_stage` (`'before_approval' | 'after_approval'`, default `'before_approval'`) to `core.checklist_section` and exposes it in `api.checklist_section_upsert`, `api.checklist_template_detail`, `api.checklist_template_version_clone`, and `api.checklist_item_upsert` inheritance.
- Upgrades `private.assert_checklist_editable(uuid, text)` to enforce stage-aware editing (`before_approval` editable in `draft` only; `after_approval` editable in `draft` and `onboard_approved`, locked once submitted/under_review/approved/released) across checklist results, applicability overrides, particulars, findings, and evidence attachments.
- Upgrades `private.report_content_hash(uuid, boolean)` so Stage 1 onboard approval seals `before_approval` items (`p_include_after_approval := false`) while Stage 2 submit/review/release seals all checklist items (`p_include_after_approval := true`).
- Enforces `private.after_approval_checklist_issues(v_job.id)` in `api.job_report_submit` before technical review submission.
- Removes the redundant `api.job_checklist_post_approval_update` RPC.

## Destructive changes

allow-destructive: MMS-TWO-STAGE-CHECKLIST — drops obsolete api.job_checklist_post_approval_update (superseded by stage-aware api.job_checklist_entry_upsert) and replaces function signatures for private.assert_checklist_editable(uuid), private.report_content_hash(uuid), and api.checklist_section_upsert(...) with backward-defaulted parameter additions. No table data is dropped.

## Rollback / Forward-Fix Strategy

Forward-fix via a subsequent migration if signature or guard adjustments are needed; `core.checklist_section.default_completion_stage` is an additive column with a safe default (`'before_approval'`) and no persisted rows are lost.
