# Migration review: 20261229T062142Z_remove-notation-required-qualification

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`. (None — small catalog table column drop.)
- [x] Backfills are in `post.sql` and are idempotent. (None required.)
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part. (None.)
- [x] Round-trip plan is empty.

## Destructive changes

allow-destructive: DROP COLUMN core.class_notation.required_qualification_code, DROP FUNCTION private.assert_notation_qualification, DROP FUNCTION api.class_notation_upsert (21-arg overload), and DROP/recreate views api.class_notations & api.ship_class_notations — Surveyor qualifications are governed by survey scope and ship type (RO Code Appendix 1 / IACS PR7), not individual class notations; required_qualification_code was unused across all seeded notations and removed across UI, API, and schema.

## Rollback / Forward-fix

Forward-fix by adding nullable `required_qualification_code varchar(60)` back to `core.class_notation`, restoring `private.assert_notation_qualification` and the 21-arg `api.class_notation_upsert` overload, and recreating `api.class_notations` and `api.ship_class_notations`.
