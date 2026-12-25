# Migration Review — `ecert-storage-and-review-fixes`

- **Reviewed by**: Engineering Review (a88cdd8 follow-up)
- **Reviewed at**: 2026-12-24
- **Risk level**: Low–Medium (additive nullable/defaulted columns and SECURITY DEFINER function signature upgrades)
allow-destructive: Drops superseded overloads of `api.certificate_allocate_utn(uuid, uuid)` and `api.certificate_record_issued_pdf(11 args)` immediately replaced by their expanded signatures with optional trailing defaults (`p_ship_id`, `p_issued_pdf_storage_key`); no table data is dropped.

## Summary of Changes
1. **Signed PDF storage persistence (EC-1)**: Added nullable `issued_pdf_storage_key text` to `fleet.certificate` and `survey.certificate_line`, protected it in `private.guard_certificate_issuance_immutability()`, updated `api.certificate_record_issued_pdf` and `api.certificate_render_context`, and copied it during report posting (`private.job_report_post`).
2. **Onboard-issued UTN verification (EC-2)**: Extended `api.certificate_verify_public` to verify onboard-locked/posted `survey.certificate_line` records prior to office release with identical IMO-gated minimization.
3. **Template content-author four-eyes (EC-7)**: Added `content_author_ids uuid[] not null default '{}'` to `core.certificate_template` and blocked self-publishing by any content author in `api.certificate_template_publish`.
4. **Ship/certificate consistency, scope fix & capability alignment (EC-8, §3.2)**: Fixed `private.assert_ship_in_scope` to receive `fleet.ship.responsible_office_unit_id`, added optional `p_ship_id` validation to `api.certificate_allocate_utn`, and enforced `private.assert_capability('cert.issue')` / `private.assert_capability('cert.template.publish')`.
5. **Waiver actor preservation (SE-2 residual)**: Added `waived_by uuid` to `survey.class_admission_requirement` and checked `(resolved_by = private.uid() or waived_by = private.uid())` in `api.class_admission_decide`.

## Rollback / Forward-Fix Strategy
- **Forward-fix**: All DDL additions are nullable or defaulted (`issued_pdf_storage_key`, `content_author_ids`, `waived_by`), so any RPC logic issue can be fixed forward by deploying a subsequent migration replacing the affected `api.*` or `private.*` function without downtime or data loss.
- **Rollback**: If required before production traffic relies on the new columns, a follow-up migration can restore the prior 2-argument / 11-argument RPC overloads and leave the additive columns unused until safe to drop.

## Verification Checklist
- [x] Round-trip `db:plan` clean (no schema drift)
- [x] `SECURITY DEFINER` functions set `search_path = ''` and revoke `PUBLIC` execute
- [x] `db:check`, `db:baseline:verify`, `release:check`, `check:types-fresh`, and `db:test` verified
