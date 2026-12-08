# Migration review: 20261207T144102Z_organization-create

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (none).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: adds `api.organization_create` (`SECURITY DEFINER`, `SET search_path = ''`, restricted to `int_surveyor`, `int_auditor`, `int_coordinator`, `int_manager`, `int_sysadmin`, enforces `party.organization.create` authority & break-glass rules, office scope, and emits `party.organization.created`).
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: REVOKE EXECUTE ON FUNCTION organization_create — pre-prod-organization-create — Restrict execute privilege on new SECURITY DEFINER function from PUBLIC before granting explicit operational roles.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To roll back, issue a forward-fix migration dropping `api.organization_create(text, text, uuid, text)` (with explicit `allow-destructive` justification), or rebuild disposable databases with `npm run testenv:reset`.
