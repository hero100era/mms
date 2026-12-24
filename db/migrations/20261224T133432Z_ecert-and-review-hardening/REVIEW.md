# Migration review: 20261224T133432Z_ecert-and-review-hardening

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary

Hardens e-Certificate issuance and statutory authority controls (2026-12-24 code review):
- Adds `private.guard_certificate_issuance_immutability()` write-once `BEFORE UPDATE` triggers on `fleet.certificate` and `survey.certificate_line` (CE-2).
- Adds `api.certificate_allocate_utn` with row locking, 64-bit DB-generated UTN, scope checks, and status/state gates (CE-1, CE-3, CE-5, CE-6).
- Tightens `api.certificate_record_issued_pdf` to write-once with scope and state gates and removes Layer-2 `ship_certificate_data` mutation during issuance (CE-2, CE-3, CE-4).
- Minimizes public verification output in `api.certificate_verify_public` (CE-6).
- Enforces four-eyes publishing on `api.certificate_template_publish` and removes `int_sysadmin` from statutory authority editors in `48_flag_delegation.sql` and `51_certificate_templates.sql` (CE-8, SE-1).
- Adds waiver-vs-decider SoD in `api.class_admission_decide` (SE-2), `qual.practical.sign_off` capability check on inline sign-off (§3.3), and explicit `sign_off_basis` audit metadata (SE-3).
- Syncs `private.report_build_snapshot` `rowVersion` fields from `5fa0a42`.

## Destructive changes

allow-destructive: REVOKE EXECUTE ON FUNCTION — REVIEW-2026-12-24 (SE-1 / CE-8) — Removes int_sysadmin execute privileges from statutory authority editors and certificate template publishing functions in favor of int_compliance and int_manager.

## Rollback / forward-fix strategy

This migration only creates/replaces functions, adds two `BEFORE UPDATE` immutability triggers, and tightens `EXECUTE` grants—no table columns or rows are dropped. To roll back or forward-fix, apply a new forward migration restoring the prior function bodies/grants or dropping the immutability triggers if an emergency operational override is required.
