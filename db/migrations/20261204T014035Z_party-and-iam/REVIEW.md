# Migration review: 20261204T014035Z_party-and-iam

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none; clean initial domain layer creation).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (initial empty table creation).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: External parties/companies, application users, roles, staff positions, authority bindings, and row-level security policies.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `npm run db:check`).

## Destructive changes

None (initial schema layer creation for party, iam).

allow-destructive: CHECK constraint literals ('qual.revoke', 'cert.revoke') — DESIGN-BASELINE — string literals in domain action-code CHECK constraint trigger the static revoke-pattern check; no REVOKE or destructive DDL is present.

## Rollback / Forward-Fix Strategy

Design-stage consolidated baseline layer; roll back by dropping/rebuilding the scratch database or issuing a forward-fix migration.
