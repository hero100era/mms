# ADR-0045: Certificate Template Management, 3-Layer Data Capture, RML PDF Rendering, PAdES Signing & Public UTN Verification

- **Status**: Accepted
- **Date**: 2026-12-20
- **Supersedes**: None
- **Related**: ADR-0039 (Survey Job Reporting Workflow), ADR-0041 (Flag Certificate Issuance Policy), ADR-0044 (Onboard Survey Statement Management)

## Context

Classification societies and Recognized Organizations (ROs) issue both Class and Statutory certificates across multiple Flag Administrations, validity types (`F` Full Term, `I` Interim, `S` Short Term, `C` Conditional), and document outcomes (`CONVENTION_CERT`, `SOC`, `NATIONAL_CERT`, `EXEMPTION_CERT`). Under IMO **FAL.5/Circ.39/Rev.2** (Guidelines for the Use of Electronic Certificates), electronic certificates must:

1. Be consistent with IMO formats and Flag Administration authorization wording.
2. Carry a **Unique Tracking Number (UTN)** and machine-readable verification link / QR code so Port State Control (PSC), Flag Administrations, and stakeholders can verify validity online.
3. Be protected against edits, modifications, or revisions (tamper-evident PDF with PAdES digital signature and cryptographic hash).
4. Never drift after issuance when mutable vessel particulars (owner, ship name, class notation, or template wording) change later.

Additionally, surveyors and coordinators must not be forced to re-enter recurring technical supplement particulars (e.g., ILLC freeboards, SOLAS Form E lifesaving counts, Form R GMDSS sea areas, IOPP Form A/B equipment) on every Interim-to-Full-Term conversion, 5-year renewal, or administrative re-issue.

## Decision

### 1. Versioned Certificate Templates in Admin (`/admin/certificate-templates`)

Replace the legacy filesystem columns (`file_path_xml`, `file_path_html`, `file_path_pdf`) on `core.certificate_template` and widen template codes to `varchar(32)` across `core.certificate_template`, `fleet.certificate`, `fleet.ship_certificate_data`, and `survey.certificate_line` to support:

- **Template Targeting**: `cert_code`, optional `flag_code`, optional `validity_type`, optional `document_outcome_code`.
- **Governance Lifecycle**: `status` in `('draft', 'published', 'retired')`, `parent_template_code` for revision lineage, `published_at`/`published_by`, `retired_at`/`retired_by`. Once `published`, RML content is immutable; changes create a new `draft` revision via clone.
- **Stored RML & Schema**: `rml_content text`, `rml_sha256 text`, and `field_schema jsonb` (array of declared/auto-discovered `{{form.*}}` fields).
- **Hierarchical Resolution** (`api.certificate_template_resolve`): Ranked match for `(cert_code, flag_code, validity_type, document_outcome_code)` preferring exact flag + validity + outcome matches, falling back to flag-agnostic (`flag_code IS NULL`) and validity-agnostic (`validity_type IS NULL`) published templates.
- **Admin UI**: Unified `/admin/certificate-templates` page under `Technical & Survey Standards` (`int_compliance`, `int_manager`, `int_sysadmin`) supporting `.rml` file upload or inline editing, `RML2PDF.parse()` validation, auto-discovery of `{{form.*}}` fields, live **Sample Ship PDF Preview** (`GET /admin/certificate-templates/:code/preview`), and `Publish` / `Retire` / `New Revision` actions.

### 2. 3-Layer Certificate Data Capture & Carry-Forward

1. **Layer 1 — Canonical Master Data** (auto-pulled, never re-typed): `fleet.ship`, `fleet.ship_party` (Registered Owner, ISM/DOC Company), `fleet.ship_class_notation`, `core.flag`, `survey.job` (port, completion date, attending surveyor), and `fleet.certificate_endorsement`.
2. **Layer 2 — Living Ship Certificate Profile** (`fleet.ship_certificate_data`, unique per `(ship_id, cert_code)`): Persists the current `form_data jsonb` for certificate-specific technical fields (`{{form.*}}`). Whenever a certificate is issued or released, its `form_data` automatically writes back to `fleet.ship_certificate_data`. Subsequent Interim→Full-Term conversions, renewals, and re-issues auto-prefill from Layer 2 (or the prior certificate) so surveyors edit only what changed.
3. **Layer 3 — Immutable Issuance Snapshot** (`fleet.certificate.data_snapshot jsonb`, `survey.certificate_line.data_snapshot jsonb`): Freezes the complete merged render context (Layer 1 + Layer 2 + issuance dates/place/UTN/endorsements) when the PDF is generated so issued certificates remain auditable and immutable.

### 3. Deterministic RML Binding, PDF Rendering & PAdES Digital Signing

- **Binder (`apps/web/app/certificates/rml-template-binder.ts`)**: XML-escaping substitution for `{{ship.*}}`, `{{party.*}}`, `{{cert.*}}`, `{{flag.*}}`, `{{job.*}}`, `{{form.*}}`, plus `{{#each endorsements}}...{{/each}}` and `{{#if ...}}...{{/if}}` blocks. Automatically injects a `DRAFT — NOT FOR USE`, `WITHDRAWN`, or `SUPERSEDED` watermark into `<pageGraphics>` when rendering non-active or draft certificates.
- **Rendering (`packages/rml2pdf`)**: Compiles bound RML (including `<barCode code="QR">` pointing to `/verify/:utn`) into a PDF buffer.
- **PAdES Signing (`packages/pdf-signer`)**: Signs issued certificate PDFs with `PdfSigner` (`P12Provider` or `PemProvider` via `MMS_CERT_SIGN_*` env vars, or ephemeral self-signed dev mode via `MMS_CERT_SIGN_DEV_SELF_SIGNED=1`; falls back gracefully to `signature_level = 'unsigned'` if unconfigured). Records `pdf_sha256`, `signed_at`, `signer_subject`, `signature_level`, and `utn`.

### 4. Public Unauthenticated Verification Portal (`/verify` & `/verify/:utn`)

- Exposes `api.certificate_verify_public(p_utn text, p_imo_number text default null)` (`security definer`, granted to `web_anon` and authenticated roles) returning **only** IMO FAL.5/Circ.39/Rev.2 verification fields (UTN, status, certificate number & version, ship name & IMO, flag, certificate type, validity type, issue/expiry/extended dates, endorsement dates/places, PAdES signature status, and SHA-256 fingerprint) with zero internal UUIDs, PII, or remarks.
- Public unauthenticated routes `GET /verify` and `GET /verify/:utn` render a strict-CSP verification card suitable for Port State Control and QR code scans.

## Consequences

- Historical issued certificates remain permanently reproducible and verifiable even after vessel ownership, name, class notation, or template revisions change.
- Surveyors only enter certificate-specific technical particulars once per vessel and certificate type; all subsequent renewals, conversions, and endorsements carry forward automatically.
- `web_anon` receives execute permission solely on `api.certificate_verify_public` with strict output minimization; no table-level anonymous read access is granted.
