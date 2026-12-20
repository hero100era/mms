# ADR-0044: Onboard Survey Statement Management & Unified Stage 1 Onboard Approval

- **Status:** Accepted
- **Date:** 2026-12-19
- **Builds on:** ADR-0029 (Survey Job Separation & Deficiency Lifecycle), ADR-0039 (Survey Job Reporting Workflow), ADR-0040 (Survey Checklist Management), ADR-0043 (Retroactive Requirements Management)

## Context

In maritime classification and statutory survey practice (IACS Procedural Requirements and IMO RO Code), the attending surveyor hands the Master a signed **Onboard Survey Statement** (often titled *Statement of Survey* or *Interim Survey Status*) immediately upon completing onboard attendance. The Master relies on this document for Port State Control (PSC), Charterers, and Flag Authorities during the interval before Head Office completes technical review and posts official register updates.

Previously, MMS separated Stage 1 Onboard Approval (`api.job_report_onboard_approve`, surfaced in `?section=approval`) from the Onboard Survey Statement UI (`?section=statement`), which only offered manual per-row *"Stamp Issued Onboard"* toggles and rendered live mutable report data without a watermark or formal statement record. This created four operational gaps:

1. **Fragmented workflow**: Surveyors had to visit `?section=statement` to stamp rows and print HTML, then switch to `?section=approval` to grant Stage 1 Onboard Approval — even though `job_report_onboard_approve` already locks and auto-stamps onboard certificates and public findings.
2. **Unsealed output**: `?format=statement` rendered mutable live lines rather than the frozen `onboard_snapshot` sealed at Stage 1, and did not watermark pre-issuance drafts.
3. **Missing document control**: There was no first-class `survey.survey_statement` entity with a sequential Statement Number, Class Status declaration, port of issuance, Master acknowledgment tracking, Master-countersigned PDF link (`signed_document_id`), or superseding chain when an onboard-locked certificate is withdrawn and replaced (`job_certificate_line_withdraw_and_replace`) before Head Office release.
4. **Incomplete PSC/Master content**: The printable statement did not separate newly imposed vs. cleared Conditions of Class / Statutory Deficiencies from Memos/Recommendations, omitted Certificate Endorsement Kind, and did not reflect applicable Retroactive Requirements (ADR-0043).

## Decision

### 1. Issuing the Onboard Survey Statement IS Stage 1 Onboard Approval

- `?section=statement` becomes the primary operational workspace for **Stage 1 Onboard Approval**.
- While a report is in `draft`, the surveyor can preview a prominently watermarked **`DRAFT PREVIEW — NOT ISSUED ONBOARD`** HTML statement with the Master/Chief Engineer, verify Stage 1 readiness checks, and execute **Issue Onboard Statement & Grant Onboard Approval (Stage 1)**.
- Calling `api.job_report_onboard_approve` atomically:
  1. Verifies Stage 1 completeness (attendance, survey lines, mandatory `before_approval` checklists).
  2. Locks `survey.survey_line`, active `survey.certificate_line`, and non-private `survey.finding_line`, auto-stamping `issued_onboard_at`.
  3. Seals `onboard_content_hash` and `onboard_snapshot` (including applicable ship Retroactive Requirements).
  4. Transitions `survey.job_report.status` from `draft` to `onboard_approved` (leaving `after_approval` checklists, private findings, and supporting docs open for Stage 2).
  5. Inserts an immutable `survey.survey_statement` row (`statement_kind = 'final_onboard'`, `status = 'issued'`) with a unique sequential `statement_no` (`STMT-<JOB8>-<SEQ2>`), `class_status`, `issued_place`, `master_name`, `master_rank`, `remarks`, `content_hash`, and `content_snapshot`.

### 2. First-Class `survey.survey_statement` Lifecycle

- **`issued`**: Created atomically upon Stage 1 Onboard Approval. Rendered strictly from its immutable `content_snapshot` with its Statement No. and SHA-256 seal hash.
- **`acknowledged`**: Recorded via `api.job_survey_statement_acknowledge` when the Master / Owner's Representative signs/acknowledges receipt, capturing `master_name`, `master_rank`, `master_acknowledged_at`, and optional `signed_document_id` (referencing an uploaded scanned/e-signed PDF in `core.document`).
- **`superseded` → `revised`**: When an onboard-locked certificate is withdrawn and replaced (`api.job_certificate_line_withdraw_and_replace`) or a controlled pre-release correction is required while `status = 'onboard_approved'`, the lead surveyor or manager invokes `api.job_survey_statement_reissue`. The prior active statement is marked `superseded` (never deleted), `job_report.onboard_snapshot` and `onboard_content_hash` are refreshed, and a new `revised` statement row (`sequence_no + 1`, `supersedes_statement_id`) is issued.
- A partial unique index `survey_statement_active_uk` enforces at most one active (`issued` or `acknowledged`) statement per `job_report_id`.

### 3. Enriched PSC-Ready Statement Rendering

`renderOnboardStatementHtml` renders:
- Clear **DRAFT PREVIEW — NOT ISSUED ONBOARD** watermark when no issued statement exists, vs. **OFFICIAL ONBOARD SURVEY STATEMENT** (with Statement No., Kind, Class Status, Port of Issuance, SHA-256 Seal Hash, and Master Acknowledgment status) once issued.
- **Section 1**: Surveys / Audits Attended Onboard.
- **Section 2A**: Conditions of Class & Statutory Deficiencies (explicitly tagged **Imposed / Open** vs. **Cleared / Closed Onboard**).
- **Section 2B**: Memos & Recommendations Issued Onboard.
- **Section 3**: Certificate Actions Issued / Endorsed Onboard (including Endorsement Kind).
- **Section 4**: Applicable Retroactive Requirements Status (from ADR-0043 snapshot, when present).
- **Section 5**: Attending Surveyor Remarks & Dual Signature Blocks.

## Consequences

- Surveyors have a single, intuitive onboard close-out workflow on `?section=statement`, while `?section=approval` stays focused on Stage 2 (Post-Attendance Submission, Countersign, Technical Review, Head Office Release, and Amendment).
- Every statement handed to a vessel Master is cryptographically sealed, numbered, traceable to its Master-countersigned copy, and preserved across revisions for RO Code audits.

## PDF Generation (`packages/rml2pdf`)
- Official and draft-preview Onboard Survey Statement PDFs are rendered deterministically server-side via `packages/rml2pdf` (`apps/web/app/jobs/statement-pdf-renderer.ts`) and served at `GET /reports/:reportId?format=statement_pdf` (supporting optional `&statement=<uuid>` and `&download=1`).
