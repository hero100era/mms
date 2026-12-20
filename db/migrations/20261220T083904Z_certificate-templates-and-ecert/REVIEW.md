# Migration review: 20261220T083904Z_certificate-templates-and-ecert

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP VIEW — ADR-0045 — `api.ship_certificates` must be dropped in `pre.sql` before widening `core.certificate_template.code` and `fleet.certificate.template_code` from `varchar(10)` to `varchar(32)`; the view is recreated with the new e-certificate columns in `schema.sql`.
allow-destructive: DROP COLUMN — ADR-0045 — Clean cutover removing legacy unused `file_path_xml`, `file_path_html`, and `file_path_pdf` columns from `core.certificate_template`; replaced by inline versioned `rml_source` and `schema_json` rendered dynamically via `packages/rml2pdf`.
allow-destructive: DROP FUNCTION — ADR-0045 — `api.job_report_certificate_line_upsert` signature extended with `p_template_code`, `p_place_of_issue`, and `p_form_data`; recreated in `schema.sql` with the updated parameter list.

## Rollback / Forward-fix strategy

Forward-fix preferred: the new e-certificate tables (`fleet.ship_certificate_data`), columns (`rml_source`, `schema_json`, `utn`, `data_snapshot`, `pdf_sha256`, `template_code`, `place_of_issue`, `form_data`), and views (`api.certificate_templates`, `api.ship_certificate_data`) are additive alongside the intentional clean cutover of unused `file_path_*` columns on `core.certificate_template`. Any schema or RPC adjustment should be shipped via a forward-fix migration.
