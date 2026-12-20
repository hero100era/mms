-- ADR-0045: allow web_anon to invoke api.certificate_verify_public only (no table/view grants).
grant usage on schema api to web_anon;
