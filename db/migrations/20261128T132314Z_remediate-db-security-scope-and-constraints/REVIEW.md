# Migration review: 20261128T132314Z_remediate-db-security-scope-and-constraints

Systematic DB security, scope, constraint, and audit remediation.

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
      Additive CHECK constraints (`org_unit_valid_bounds_ck`, `routing_rule_valid_bounds_ck`,
      `ship_party_valid_bounds_ck`) use `NOT VALID` followed by `VALIDATE CONSTRAINT`.
- [x] Backfills are in `post.sql` and are idempotent. N/A: no data backfill required.
- [x] Regulated-data impact reviewed. `private.emit_event` now captures `user_agent`;
      `api.document_version_promote` emits `core.document.promoted`;
      `api.staff_position_close` and `api.emergency_suspend_user` emit `auth.user.suspended`
      when suspending active users.
- [x] `nontx.sql` statements are independent of the transactional part. N/A: no `nontx.sql`.
- [x] Round-trip plan is empty (verified by `db:plan`).

## Changes

- **Privilege minimisation & bypass fixes:**
  - `private.is_approved_scanner(text)`: revoked `EXECUTE` from `web_anon` (worker-only).
  - `api.document_versions`: revoked `SELECT` from `worker`.
  - `api.survey_request_{accept,request_clarification,reject,transfer}`: revoked `EXECUTE` from `int_viewer` and `int_compliance`.
  - `api.document_version_promote`: replaced nullable `v_role not in (...)` guard with `coalesce(private.active_role(), '')` + `private.is_worker()` so non-session DB roles cannot bypass checks; emits `core.document.promoted`.
  - `audit_trail.excluded_column`: granted `SELECT` to `int_compliance`, `int_sysadmin`, `audit_sealer`, `worker` to match RLS policy.
- **Scope, authority, and break-glass gates:**
  - `private.my_units()`: now resolves `core.org_unit_coverage` symmetrically with `private.my_offices()`.
  - `private.pre_request()`: refuses requests when `iam.break_glass_account.enabled = false`.
  - `api.position_proposal_reject`: uses `assert_authority('hr.position.set')`, self-rejection check, and conditional `assert_in_scope(unit_id)`.
  - `api.staff_position_set` / `api.staff_position_close`: explicit `assert_not_break_glass('hr.position.set')`, active internal `line_manager_id` validation, non-truncating future `valid_from` role cutoff, and `auth.user.suspended` emission.
  - `api.emergency_suspend_user`: emits `auth.user.suspended` on status change.
- **Temporal integrity & audit context:**
  - `api.org_coverage_set`, `api.routing_rule_set`: validate active target units, deterministic UUID locking, and `clock_timestamp()` boundaries to prevent empty range collapse on repeated in-transaction calls.
  - Added `[)` `valid_bounds_ck` on `core.org_unit`, `core.routing_rule`, and `fleet.ship_party`.
  - `private.emit_event`: populates `audit_trail.event.user_agent` from request headers.

## Review metadata

**Security review: REQUIRED before production release.** Changes grants, `SECURITY DEFINER`
function bodies, `pre_request()`, and authority/scope logic.

## Rollback / forward-fix strategy

Forward-fix preferred: restore prior `REVOKE`/`GRANT` or function bodies in a forward migration; `NOT VALID` + `VALIDATE CONSTRAINT` checks can be dropped via `ALTER TABLE ... DROP CONSTRAINT` if unexpected legacy rows exist before freeze.

## Destructive changes

Only `REVOKE` statements removing redundant/over-broad grants from `web_anon`, `worker`,
`int_viewer`, and `int_compliance`. No tables, columns, rows, or functions are dropped.

<!-- allow-destructive: REVOKE EXECUTE on private.is_approved_scanner/api.survey_request_* and REVOKE SELECT on api.document_versions from web_anon, worker, int_viewer, int_compliance — remediation — tightens least-privilege boundaries cleanly while preserving SQLSTATE 42501 denials -->
