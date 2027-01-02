# Migration Review: 20270102T121451Z_fix-org-responsible-office-null-scope

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none present).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (not applicable; function replacement only).
- [x] Backfills are in `post.sql` and are idempotent (none present).
- [x] Regulated-data impact reviewed (aligns `api.organization_set_responsible_office` null handling with `api.organization_update`, `api.organization_create`, and `private.assert_ship_in_scope`: unassigned/null targets require global scope and fail closed with `42501 out_of_scope` instead of `22023 unit_required`).
- [x] `nontx.sql` statements are independent of the transactional part (none present).
- [x] Round-trip plan is empty (`npm run db:plan` verified clean round trip).

- **Scope**: Replaces `api.organization_set_responsible_office` (`SECURITY DEFINER`, `set search_path = ''`) to check `is not null` before calling `private.assert_in_scope(...)` on both the existing and target `responsible_office_unit_id`, requiring global scope (`is_global`) otherwise.
- **Security**: Fail-closed; non-global callers cannot claim an unassigned company or clear a company's responsible office (`42501 out_of_scope`). Needs `security-review` label and two reviewers per AGENTS.md (`SECURITY DEFINER` function change).
- **Lock & Safety**: Function replacement only; no table rewrites, data mutations, or long-held locks.
- **Rollback / Forward-Fix Strategy**: Forward-fix by issuing a subsequent migration that replaces `api.organization_set_responsible_office` with the desired scope-check body.

## Destructive changes

None.
