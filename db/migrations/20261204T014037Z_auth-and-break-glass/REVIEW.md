# Migration review: 20261204T014037Z_auth-and-break-glass

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none; clean initial domain layer creation).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (initial empty table creation).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: Authentication flows, password hashing and lockout throttling, session lifecycle, OAuth credentials, TOTP MFA, and break-glass emergency access.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `npm run db:check`).

## Destructive changes

None (initial schema layer creation for auth).

## Rollback / Forward-Fix Strategy

Design-stage consolidated baseline layer; roll back by dropping/rebuilding the scratch database or issuing a forward-fix migration.
