# Migration review: 20261215T024040Z_rectification-review-f16-f17

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason. (No destructive statements in this migration.)
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`. (No table/index/constraint DDL in this migration.)
- [x] Backfills are in `post.sql` and are idempotent. (No backfill required.)
- [x] Regulated-data impact reviewed. (Closes external portal visibility leaks on ship-linked survey requests, request items, documents, certificates, survey audits, and findings; blocks all direct MMS certificate minting; prevents provisional cycles from showing overdue derived status.)
- [x] `nontx.sql` statements are independent of the transactional part. (No `nontx.sql` needed.)
- [x] Round-trip plan is empty (the generator checks this).

## Summary of Changes (Follow-Up Review Findings F-17, F-07, F-10)
- **F-17**: Updates `survey_request_ext_read`, `survey_request_item_ext_read`, `private.can_read_document` (`survey_request` branch), `certificate_ext_read`, `survey_audit_ext_read`, and `finding_comment_ext_read` so ship-linked rows always enforce `private.ext_can_read_ship(ship_id)` and only fall back to `org_id = any(private.my_org_ids())` when `ship_id is null`.
- **F-07**: Unconditionally blocks `issuing_society_code = 'MMS'` in `api.ship_certificate_create` for all roles (including `int_manager` and `int_sysadmin`), ensuring all MMS certificates are issued through the ADR-0039 four-eyes report release workflow.
- **F-10**: Guards `api.survey_schedule.derived_status` to return `'provisional'` when `sc.is_provisional` is true.

## Rollback / Forward-Fix Strategy
- Forward-only migration: all statements are `ALTER POLICY`, `CREATE OR REPLACE FUNCTION`, and `CREATE OR REPLACE VIEW` with zero destructive DDL.
