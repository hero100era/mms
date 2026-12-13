-- Pre-migration cleanup for 2-stage survey report approval (onboard_approved).
-- Drops survey.job_report_open_uk so pgschema can recreate it concurrently in nontx.sql
-- without generating a post-schema RENAME referencing a nontx-deferred _pgschema_new index.
drop index if exists survey.job_report_open_uk;
