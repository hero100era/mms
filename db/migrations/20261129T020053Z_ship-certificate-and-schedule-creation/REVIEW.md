# Migration review: 20261129T020053Z_ship-certificate-and-schedule-creation

Add read-only certificate & survey/audit catalog lookup views and `SECURITY DEFINER`
creation RPCs (`api.ship_certificate_create`, `api.ship_survey_audit_create`) for vessel
detail management.

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
      N/A: additive views and functions only.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
      N/A: no table or index DDL.
- [x] Backfills are in `post.sql` and are idempotent. N/A: no data backfill required.
- [x] Regulated-data impact reviewed. `api.ship_certificate_create` and
      `api.ship_survey_audit_create` restrict execution to operational/technical roles
      (`int_surveyor`, `int_auditor`, `int_coordinator`, `int_manager`), enforce
      `private.assert_not_break_glass`, set change context, and emit `fleet.certificate.created`
      and `fleet.survey_audit.created`.
- [x] `nontx.sql` statements are independent of the transactional part. N/A: no `nontx.sql`.
- [x] Round-trip plan is empty (verified by `db:plan`).

## Rollback / forward-fix strategy

Forward-fix preferred: drop or replace the additive `api.*` lookup views and `api.ship_certificate_create` / `api.ship_survey_audit_create` functions in a forward migration.

## Destructive changes

Only `REVOKE ALL ON FUNCTION ... FROM PUBLIC` on the new functions before granting `EXECUTE` to authorized operational roles.

<!-- allow-destructive: REVOKE ALL ON FUNCTION api.ship_certificate_create/ship_survey_audit_create FROM PUBLIC — ship-certificate-and-schedule-creation — standard least-privilege template before role grants -->
