-- Columns that must never be copied into audit_trail.change_log.
insert into audit_trail.excluded_column (schema_name, table_name, column_name, mode, reason) values
  ('iam', 'password_credential', 'hash', 'omit', 'password hash'),
  ('iam', 'one_time_token', 'token_hash', 'omit', 'single-use token hash'),
  ('iam', 'totp_credential', 'secret', 'omit', 'TOTP shared secret'),
  ('iam', 'session', 'data', 'omit', 'session payload may contain OAuth transaction material'),
  ('core', 'outbox', 'payload', 'omit', 'outbox payload may contain single-use reset/invite tokens or PII'),
  ('audit_trail', 'seal', 'batch_hash', 'omit', 'seal batch hash metadata'),
  ('audit_trail', 'seal', 'prev_seal_hash', 'omit', 'seal chain previous hash metadata'),
  ('audit_trail', 'seal', 'seal_hash', 'omit', 'seal hash digest metadata'),
  ('audit_trail', 'forwarder_watermark', 'last_batch_hash', 'omit', 'forwarder watermark batch hash metadata'),
  ('audit_trail', 'crypto_shred_key', 'encrypted_key', 'omit', 'encrypted data encryption key material'),
  ('audit_trail', 'crypto_shred_key', 'key_fingerprint', 'omit', 'crypto shred key fingerprint'),
  ('audit_trail', 'crypto_shred_key', 'key_status', 'omit', 'crypto shred key lifecycle status'),
  ('audit_trail', 'change_log', 'row_key', 'omit', 'change log composite row key metadata'),
  ('core', 'breakdown_template_node_particular', 'attr_key', 'omit', 'attribute specification key'),
  ('core', 'checklist_item_particular', 'attr_key', 'omit', 'attribute specification key'),
  ('fleet', 'ship_breakdown_node_particular', 'attr_key', 'omit', 'attribute specification key'),
  ('survey', 'checklist_entry_particular', 'attr_key', 'omit', 'attribute specification key'),
  ('core', 'class_notation_parameter', 'param_key', 'omit', 'class notation parameter key'),
  ('core', 'org_unit_alias', 'external_key', 'omit', 'external directory alias key'),
  ('survey', 'job_report', 'content_hash', 'omit', 'report canonical content sha256 digest'),
  ('survey', 'job_report', 'onboard_content_hash', 'omit', 'onboard approved report canonical content sha256 digest'),
  ('survey', 'survey_statement', 'content_hash', 'omit', 'onboard survey statement canonical content sha256 digest'),
  ('fleet', 'certificate', 'issued_pdf_storage_key', 'omit', 'issued e-Certificate signed PDF object storage key'),
  ('survey', 'certificate_line', 'issued_pdf_storage_key', 'omit', 'issued e-Certificate line signed PDF object storage key'),
  ('survey', 'class_admission_assessment', 'request_idempotency_key', 'omit', 'class admission survey request idempotency key')
on conflict (schema_name, table_name, column_name) do update
  set mode = excluded.mode, reason = excluded.reason;

