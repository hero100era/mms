# Migration review: 20261227T141235Z_certificate-survey-completion-gate

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Only replaces `private.certificate_line_issuance_issues(uuid, date)`.

## Rollback / forward-fix strategy

Forward-fix preferred: restore the prior body of `private.certificate_line_issuance_issues(uuid, date)` in a follow-up migration if needed; no table or column changes are introduced.
