# Migration review: 20261208T142901Z_entra-manager-and-transfer-drift

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (`iam.position_proposal` is a small HR queue table).
- [x] Backfills are in `post.sql` and are idempotent (default `'initial'` for `proposal_kind`).
- [x] Regulated-data impact reviewed: adds `line_manager_id`, `entra_manager_oid`, and `proposal_kind` (`'initial'` | `'transfer_drift'`) to `iam.position_proposal`, extends `private.entra_sync_list_staff()` with current active position metadata for drift detection, extends `private.position_proposal_record()` to resolve Entra manager OIDs to active internal `iam.app_user` rows, and exposes the new columns on `api.position_proposals`. Entra sync continues to stage proposals only — HR confirmation via `api.position_proposal_confirm` remains mandatory.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `npm run db:check`).

## Destructive changes

allow-destructive: DROP FUNCTION / REVOKE EXECUTE ON FUNCTION — ADR-0015 / ADR-0035 — Recreate `private.entra_sync_list_staff()` (expanded `RETURNS TABLE` columns) and `private.position_proposal_record(...)` (added optional `p_entra_manager_oid` and `p_proposal_kind` defaults), revoking `PUBLIC` execute before re-granting `worker`, `int_hr`, and `int_sysadmin`.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To roll back, issue a forward-fix migration or rebuild disposable databases with `npm run testenv:reset`.
