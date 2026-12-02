# Migration review: 20261202T071031Z_drop-client-upload-digest

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: the upload digest (`core.upload.sha256`) is written by the server that read the bytes, never by the caller. This migration removes the PostgREST-callable `api.upload_mark_uploaded` (which accepted a caller-supplied digest for an upload the caller created), keeps the `auth_gateway`-only `auth.upload_mark_uploaded`, and now rejects a digest that is not 32 bytes or a byte size that is not positive. It also drops the unreferenced `auth.upload_get_state`; upload state is read through `api.upload_get_for_finalize`.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP FUNCTION api.upload_mark_uploaded(uuid, bytea, bigint, text) — CODE-REVIEW — the RPC let any authenticated uploader name their own digest; the transition is now auth_gateway-only and the digest always describes bytes the server inspected.
allow-destructive: DROP FUNCTION auth.upload_get_state(uuid) — CODE-REVIEW — unreferenced duplicate of api.upload_get_for_finalize/private.upload_get_for_finalize.

## Rollback / Forward-Fix Strategy

Forward-fix migration re-creating `api.upload_mark_uploaded` and `auth.upload_get_state` from the previous bodies and restoring their grants. Rolling back re-opens the client-trusted digest, so the forward-fix should only be applied if the BFF callback route is restored to its previous shape in the same change.
