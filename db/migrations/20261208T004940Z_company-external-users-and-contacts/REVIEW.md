# Migration review: 20261208T004940Z_company-external-users-and-contacts

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (pre-production prototype; `party.organization` and `iam.org_membership` are small/empty in migrations).
- [x] Backfills are in `post.sql` and are idempotent (none required).
- [x] Regulated-data impact reviewed: implements ADR-0036 (`party.organization_address`, `iam.user_contact`, `iam.org_membership_single_admin_ex`, `private.my_admin_org_ids`, `private.shares_active_org`, `private.is_valid_imo_number`, `api.organization_update`, `api.organization_address_*`, `api.org_member_*`, `api.org_admin_transfer`, `api.my_contact*`). All `SECURITY DEFINER` functions enforce `SET search_path = ''`, `private.caller_role()` / scope / authority checks, `private.set_change_context()`, and `audit_trail` event emission + RLS isolation.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `npm run db:plan`).

## Destructive changes

allow-destructive: REVOKE EXECUTE ON FUNCTION — ADR-0036 — Restrict execute privilege on new private and SECURITY DEFINER api functions from PUBLIC before granting explicit capability roles.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To roll back, issue a forward-fix migration or rebuild disposable databases with `npm run testenv:reset`.
