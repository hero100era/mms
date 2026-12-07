# Migration review: 20261207T133608Z_security-hardening-sync

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (none).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: syncs `auth.token_issue` (blocks self-issued `invite` tokens and checks org-unit descendants/coverage for coordinator scope), drops overly permissive `crypto_shred_key_update` RLS policy on `audit_trail.crypto_shred_key`, enforces fail-closed non-NULL upload metadata check in `api.document_create_version`, and allows worker `error` verdicts on non-quarantine `pending` versions in `private.document_version_record_scan`. All functions retain `SECURITY DEFINER` and `SET search_path = ''`.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP POLICY IF EXISTS crypto_shred_key_update ON crypto_shred_key — security-hardening-sync — Remove direct UPDATE RLS policy on audit_trail.crypto_shred_key so key shredding occurs exclusively through SECURITY DEFINER private.shred_subject_key.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To roll back, issue a forward-fix migration restoring the previous function definitions and `crypto_shred_key_update` policy, or rebuild disposable databases with `npm run testenv:reset`.
