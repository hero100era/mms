# Migration Review — `20261225T012208Z_atomic-extension-and-ecert-reconcile`

allow-destructive: REVOKE EXECUTE FROM PUBLIC on newly created least-privilege functions (api.job_report_survey_extension_grant and private.ecert_committed_storage_keys); no data or table definitions are dropped or altered.

## Summary
1. **Atomic survey extension + report survey-line postponement (`api.job_report_survey_extension_grant`, F-16)**: Combines `api.survey_extension_grant(...)` and the linked `survey.survey_line` postponement update inside a single database transaction with mandatory optimistic concurrency (`p_expected_survey_line_row_version`), rolling back the extension grant if the survey line is stale, locked, or already posted.
2. **Authoritative e-Certificate committed-key lookup (`private.ecert_committed_storage_keys`, F-17)**: Adds a `worker`/`int_sysadmin` read helper returning committed `issued_pdf_storage_key` values from `fleet.certificate` and `survey.certificate_line` so scheduled orphan PDF reconciliation never deletes a committed official PDF.

## Rollback / Forward-Fix Strategy
- **Forward-fix**: Both functions are purely additive (`CREATE OR REPLACE FUNCTION` + least-privilege grants) with no table rewrites or schema mutations; any defect can be corrected in place via a forward-fix migration.
- **Rollback**: If required prior to app adoption, drop `api.job_report_survey_extension_grant(uuid, date, text, uuid, text, boolean, integer, boolean, uuid, uuid, integer)` and `private.ecert_committed_storage_keys(text[])` with no impact on existing data or existing RPCs.
