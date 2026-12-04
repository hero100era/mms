# Migration review: 20261204T011933Z_wave5-sync

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (none).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: updates `private.enforce_upload_approved_scanner()` / `core.upload_approved_scanner_tr` to enforce approved `scanner_engine` on `INSERT` and on `upload_state`/`scanner_engine` transitions into `'clean'`/`'infected'`, revokes `PUBLIC` execute on the private trigger function, and updates `auth.totp_enrol` to refuse TOTP re-enrolment while an active lockout (`locked_until > now()`) is in effect.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None (`CREATE OR REPLACE FUNCTION`, `CREATE OR REPLACE TRIGGER`, and `REVOKE EXECUTE ... FROM PUBLIC` on `private.enforce_upload_approved_scanner()` only).

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring the previous `private.enforce_upload_approved_scanner()`, `core.upload_approved_scanner_tr`, and `auth.totp_enrol(uuid, text, text)` definitions if needed.
