# Migration review: 20261230T074613Z_flag-auth-scope-enforcement-and-catalogs

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary
- Adds `authority_kind` (`flag_state` | `notified_body` | `approved_body`) and suspension metadata (`suspended_at`, `suspended_by`, `suspend_reason`) to `qual.flag_authorization`.
- Replaces `api.flag_authorization_grant` with explicit `p_authority_kind` and strict validation of `flag_code` (`core.flag` for `flag_state`, `EU_MED`/`UK_MER` for notified/approved bodies) and `scope_codes` (active `qual.matrix_row.code`).
- Adds `api.flag_authorization_suspend` and `api.flag_authorization_reinstate` RPCs.
- Replaces `private.check_personnel_flag_authorization` with explicit `p_scope_code` enforcement across all 3 resolvers in `48_flag_delegation.sql` (Certificate, Survey, Plan Approval).
- Adds `is_statutory` to `core.certificate_type` (with idempotent `post.sql` backfill setting `false` for `CL`, `REFCS`, and `ISO9001`/`ISO14001`/`ISO45001`/`ISO50001`), exposes it on `api.certificate_types`, and uses it in `47b_job_reports_posting.sql` and `/admin/flag-delegations`.
- Adds `'cyber_resilience'` to `core.plan_approval_type.category` for Yacht Code and Cyber Resilience catalog seeds used by `/admin/flag-delegations`.

## Destructive changes

allow-destructive: DROP FUNCTION private.check_personnel_flag_authorization(uuid, text, timestamptz) and api.flag_authorization_grant(uuid, text, text[], timestamptz, timestamptz, text) and DROP VIEW api.flag_authorizations and api.certificate_types — ADR-0030/ADR-0041 — Replaced in the same transaction with updated signatures and expanded view columns.

## Rollback / Forward-Fix Strategy
- Forward-fix preferred: apply a corrective forward migration restoring previous function/view signatures or adjusting columns/constraints as needed.
