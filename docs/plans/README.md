# MMS Unified Development Record & Master Implementation Plan

This document is the **single unified record and master roadmap** of the Maritime Management System (MMS) from project inception to the current pre-production baseline (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). It consolidates the retired intermediate build, rectification, review-baseline, and environment plans into one consistent reference, paired with the active R9 feature plan in [adr-0029-survey-lifecycle-plan.md](adr-0029-survey-lifecycle-plan.md).

---

## 1. Current Baseline & Toolchain Snapshot

| Dimension | Authoritative Current Value | Source of Truth |
|---|---|---|
| **Runtime & Framework** | Node `^24.7.0 \|\| ^26.0.0`, TypeScript `7.0.2`, Remix `3.5.0` | [package.json](../../package.json), [apps/web/package.json](../../apps/web/package.json), [ADR-0002](../adr/0002-remix-version.md) |
| **Database & Data Plane** | PostgreSQL `18.7`, PostgREST `16.5`, pgschema `1.14.1` | [.tool-versions](../../.tool-versions), [db/scripts/postgres-policy.ts](../../db/scripts/postgres-policy.ts) |
| **Workloads** | 3 isolated processes: `web` (`server.ts`), `worker` (`worker.ts`), `audit_sealer` (`sealer.ts`) | [ADR-0021](../adr/0021-separate-worker-and-sealer-deployments.md), [deployment-topology.md](../runbooks/deployment-topology.md) |
| **Schema Topology** | `private`, `core`, `party`, `iam`, `auth`, `audit_trail`, `fleet`, `survey`, `qual`, `pa` (with reserved `audit` namespace for future Company Audit) | [db/schemas.txt](../../db/schemas.txt), [ADR-0006](../adr/0006-schema-boundaries.md), [ADR-0032](../adr/0032-production-baseline-and-migration-immutability.md) |
| **Migrations & Baseline** | Normalized pre-production migrations (authoritative count & latest migration in `db/FIRST_PRODUCTION_BASELINE.json` and `db/migrations.lock.json`); `FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED` | [db/migrations.lock.json](../../db/migrations.lock.json), [db/FIRST_PRODUCTION_BASELINE.json](../../db/FIRST_PRODUCTION_BASELINE.json) |
| **Repo Layout Note** | `apps/web` (`@mms/web`), `packages/{pgrst-client,test-utils,totp}`, declarative SQL per schema in `db/src/` (`main.sql` or numbered `*.sql` files; zero `\i` includes) | [AGENTS.md](../../AGENTS.md), [ADR-0001](../adr/0001-monorepo.md) |

---

## 2. Core Architectural Decisions, Trust Boundaries & Database Invariants

### 2.1 Foundational Decisions (`D1`–`D17`)
- **`D1` Modular monorepo:** `apps/web` + `packages/*` workspaces (`pgrst-client`, `totp`, `test-utils`); `db/`, `scripts/`, and `infra/` are non-workspace directories.
- **`D2` Exact toolchain pins:** Third-party versions are pinned (`npm run check` via `scripts/version-pins.test.ts`); version upgrades require explicit ADR/CI verification.
- **`D3`–`D4` Narrow-waist BFF → PostgREST:** PostgREST exposes **only `api`**. The browser never calls PostgREST directly; the BFF mints ≤ 5-minute `ES256` JWTs for human capability roles only while PostgREST validates against public JWKS (`ADR-0004`).
- **`D5` Multi-dimensional authorization:** Role (`iam.db_role`) + organizational scope (`office_unit_id` / `handling_unit_id`) + appointed position/authority (`iam.staff_position`, `iam.authority_rule`) + qualification (`qual.staff_qualification`), consolidated to 10 dimensions in [authorization-matrix.md](../security/authorization-matrix.md) (`ADR-0008`, `ADR-0026`).
- **`D6` Stable actor identity:** `iam.app_user.id` is the audit actor (`ADR-0005`); staff bind on validated Entra `(tid, oid)` and external users on `(issuer, subject)`—never email.
- **`D7` Tiered audit:** Tier 1 (`audit_trail.change_log` + `audit_trail.event` with `tx_id xid8`) commits atomically with writes; Tier 2 provides cryptographic horizon sealing (`audit_trail.seal`), WORM export, forwarding, and event reconciliation (`ADR-0007`, `ADR-0012`, `ADR-0013`).
- **`D8` Declarative pgschema migrations:** `db/src/` is diffed with `pgschema 1.14.1` against a fresh plan database (`npm run db:plan`) and validated through C1–C8 + schema lint (`npm run db:check`, `npm run db:verify`, `ADR-0010`, `ADR-0032`, `ADR-0034`).
- **`D9`–`D10` Server sessions & verified uploads:** Opaque server-side sessions in `iam.session`; file uploads land in `quarantine/` first, pass server SHA-256 + fail-closed malware scanning (`core.upload`), and promote to `documents/` only when `scan_status = 'clean'` (`ADR-0016`, `ADR-0023`).
- **`D11`–`D12` Portability & framework isolation:** Azure is the reference cloud target behind storage/mail/scanner adapters; SQL/domain logic and typed contracts stay decoupled from HTTP/Remix UI (`@mms/pgrst-client`, `@mms/totp`).
- **`D13`–`D17` Regulated transitions & scoping:** All mutations go through `SECURITY DEFINER` `api`/`auth` routines emitting audit events in the same transaction; `auth_gateway`, `worker`, and `audit_sealer` hold no PostgREST capability JWTs; location-scoped items use `office_unit_id` / `responsible_office_unit_id` while routed centre queues use `core.routing_rule.handling_unit_id` (`ADR-0009`).

### 2.2 Trust Boundaries (`T1`–`T9`) & Database Invariants (`I1`–`I15`)
- **Trust boundaries (`T1`–`T9`):** Browser input is untrusted (CSRF, `cop()`, Zod/shared validation in `actions/validation.ts`); PostgREST accepts only BFF-signed short-lived JWTs; BFF extracts client IP strictly from validated `X-Forwarded-For` hops (`MMS_TRUSTED_PROXY_HOPS`); direct DML on domain/audit tables is blocked for capability roles; `SECURITY DEFINER` routines resolve callers with `private.caller_role()` / `private.is_worker()` (`ADR-0017`, never `session_user`/`current_user`); `auth.*` stays restricted to `auth_gateway`.
- **Database invariants (`I1`–`I15`):**
  - `I1`–`I4`: Suspending/deactivating a user revokes all sessions atomically; expired/revoked assignments fail on the next statement; external `(issuer, subject)` links serialize cleanly and never leave zero sign-in methods.
  - `I5`–`I8`: Sessions exist only for human users; Entra staff require `tid` + `oid` from validated ID tokens; service accounts carry no identities/positions/memberships; no self-grants or self-positions; revoking org membership removes access immediately.
  - `I9`–`I11`: Position changes reconcile `source = 'position'` role assignments via `iam.default_role_rule` (closing the last position suspends the user); `int_sysadmin` never coexists with business roles; authority checks evaluate the position valid at action time and snapshot rule/title/grade/unit onto `audit_trail.event`.
  - `I12`–`I15`: `iam.db_role` matches bootstrap `pg_roles`; `core.org_unit` enforces acyclic hierarchy & closing guards; coverage/routing changes require `int_sysadmin` with reason; `office_unit_id` references active `station` or `regional_office`, while routed centres use `mts_centre` / `plan_approval_centre`.

---

## 3. Chronological Development History (Stages 0 → 4)

### Stage 0 — Pre-Rectification Review Baseline (`R0`)
- Captured the reviewed snapshot (`f74c90199d3b904f9a8d220d7fbcd1e96781334f`, 484 files matched against `mms-source-review.txt`) and verified the 12-command baseline matrix (`typecheck`, unit/DB suites, `db:check`, `db:spike`, `db:test`, `db:verify`).
- Established root `overrides.esbuild = "0.27.2"` mitigating `GHSA-g7r4-m6w7-qqqr` and codified the 3-process runtime split (`web`, `worker`, `sealer`).

### Stage 1 — Foundational Architecture, Auth Stream & SLICE-01 (`M1`–`M6`)
Implemented end-to-end across `db/src/`, `apps/web/`, and `packages/`:
- **Foundation (`F-01`–`F-04`):** Monorepo workspaces, Remix 3, `pgschema` spike (`npm run db:spike`), bootstrap roles (`db/bootstrap/`), and PostgREST API privilege model (`ADR-0001`, `0002`, `0006`, `0010`, `0011`). *(Earlier `psqldef` spike `0003` was retired into `ADR-0010`.)*
- **Organisation & Authority (`O-01`, `A-01`–`A-03`):** `core.region`, `core.org_unit`, `core.org_unit_coverage`, `core.routing_rule`, `iam.staff_position`, `iam.authority_rule`, Tier-1 transactional audit (`audit_trail.change_log`, `audit_trail.event`), and compliance evidence catalogs (`RC-1`–`RC-7`, [control-matrix.md](../compliance/control-matrix.md), [evidence-requirements.md](../compliance/evidence-requirements.md)).
- **Identity & Access (`I-01`–`I10`):** Entra OIDC staff SSO, external OAuth (Microsoft/Google) & password invites, `auth.resolve_entra` / `auth.resolve_external`, session management & role switching (`/profile`, `/sessions`), and the 79-rule pgTAP RLS matrix (`db/tests/rls_matrix.sql`).
- **Survey Request Walking Skeleton (`S-01`–`S-04`, [survey-request.md](../domain/survey-request.md)):** `fleet.ship`, `fleet.ship_party`, `survey.survey_request` (`draft` → `submitted` → `accepted` | `clarification_requested` | `rejected`, `transfer`), document uploads, and outbox email notifications (`pollOnce`).
- **Hardening Cards (`H-01`–`H-14`):**
  - *Completed:* `H-01` audit sealing (`ADR-0012`), `H-02` pgaudit DDL & event reconciliation (`ADR-0013`), `H-03` retention classes & crypto-shredding (`ADR-0014`), `H-04` Entra deprovisioning worker with terminal deactivation (`ADR-0015`), `H-05` ClamAV malware scan pipeline (`ADR-0016`), `H-06` CSP nonce headers, `H-08` delegated org unit administration (`ADR-0018`), `H-09` in-DB TOTP MFA (`ADR-0019`, `@mms/totp`), `H-10` dormant break-glass accounts (`ADR-0020`, `92`-day drill cadence), `H-11` worker/sealer runtime split (`ADR-0021`), `H-13` HR `iam.position_proposal` workflow, `H-14` `qual` qualification catalog & expiry rules.
  - *Remaining from backlog:* `H-07` anonymized upgrade rehearsal against production snapshot; `H-12` external security assessment (ZAP/pen test, live Key Vault/WORM); `H-15` `int_mts` role & MTS case routing; `H-16` `int_plan` role & PAC submission routing.

#### Business & Governance Decision Register (`Q1`–`Q27`, preserved from Stage 1)
| ID | Decision / Scope | Agreed Baseline |
|---|---|---|
| `Q1`, `Q1b`, `Q14`, `Q19`–`Q22` | Auth matrix, HR position authority, SoD, job titles | HR/sysadmin govern positions & units in MMS (`Entra` gates via `MMS.User`); no self-approval; junior work requires grade ≥ 3 countersign; sysadmin/compliance hold no business approvals; see [job-titles.md](../org/job-titles.md) |
| `Q2`, `Q5` | External MFA & session timeouts | External password users enforce TOTP (`H-09`); staff `60m idle / 12h max`, external `30m / 8h` |
| `Q3`, `Q16`, `Q7`, `Q9`, `Q12` | Providers, hosting & platform dependencies | Microsoft Entra + Google + email/password (`Q3`); no Entra guests as staff (`Q16`); Azure reference cloud behind adapters (`Q7`); Graph `sendMail` (`Q9`); PG 18 + `pgaudit` (`Q12`) |
| `Q4` | Delegated admin (`H-08`, `ADR-0018`, `ADR-0036`) | Implemented for regional `org_unit` create/rename/close (`parent_id`/`region_code`/`function_code` remain sysadmin-only) and company `org_admin` membership management |
| `Q6`, `Q15`, `Q18` | Statutory retention, compliance & RPO/RTO | `RC-1`–`RC-7` classes ([evidence-requirements.md](../compliance/evidence-requirements.md)); IMO RO Code / IACS PR17 / ISO 9001 / ISO 17020 / GDPR / PIPL; baseline RPO ≤ 15m / RTO ≤ 4h ([backup-restore.md](../runbooks/backup-restore.md)) |
| `Q10`, `Q17`, `Q24`–`Q27` | R9+ domain & legacy scope inputs | Ship structure breakdown templates (`core.breakdown_template`); legacy migration scope from Leonardo/LeoShip; Compliance/MTS/PAC scope rules & synthetic station fixtures (`O-01`) |

### Stage 2 — Security & Data-Integrity Rectification (`Phases R1–R8`, Gates A–E)
Executed systematic hardening across Phases `R1`–`R8`:
- **Gate A (`R1.1`–`R1.6`):** `private.caller_role()` / `private.is_worker()` definer guards & schema lint (`ADR-0017`), minimal `EXECUTE` grants, strict nonce-only CSP (`ADR-0025`), single-header `X-Forwarded-For` proxy validation ([request-context.md](../runbooks/request-context.md)), tenant-pinned Entra multi-tenant checks, and `iam.break_glass_forbidden_action` (`ADR-0022`).
- **Gate B (`R2.1`–`R2.5`):** Logical document uniqueness, `FOR UPDATE` revision serialization, durable `core.upload` state machine & fail-closed scanner factory (`ADR-0023`), `row_count = 1` (`40001`) atomic transitions (`ADR-0024`), and R2.5 temporal `[)` GIST exclusion bounds.
- **Gate C (`R3.1`–`R4.3`):** Typed Remix context (`actions/context.ts`), `@mms/pgrst-client` contracts, centralized roles/errors (`actions/errors.ts` RFC 9457 `toProblemDetails()`), shared `FormData` validation, and 1 MiB / 2 MiB / 100 MiB streaming body & upload limits.
- **Gate D (`R5.1`–`R6.3`):** Removed Remix starter shell, converted inline styles to `css()` mixins (`actions/theme.ts`), replaced raw UUID dropdowns, published [authorization-matrix.md](../security/authorization-matrix.md), added `api.explain_authority`, and enforced SoD constraints (`ADR-0026`).
- **Gate E (`R7.1`–`R8.3`):** Split runtime entrypoints (`server.ts`, `worker.ts`, `sealer.ts`), durable `core.outbox` leasing & dead-letter queue (`ADR-0027`), hardened ClamAV `zINSTREAM` client & 24h quarantine sweep, WORM verification & `ZERO_RECORD_ANOMALY` alerts, scratch-guarded `restore-drill.sh`, `check-release-gate.ts`, CI gates (`.github/workflows/ci.yml`), and exact toolchain pins (`scripts/version-pins.test.ts`).
- **Operational lessons captured:** Always notify PostgREST schema reload after `db:migrate` (`scripts/testenv-reset.ts` emits `NOTIFY pgrst, 'reload schema'`); run integration tests with browser provenance headers (`Sec-Fetch-Site` / `Origin`); seed fixtures (`db:fixtures` / `db:seed:test`) after DB reset; run `db:test` to compile PL/pgSQL bodies (`db:check` checks DDL/drift only).

### Stage 3 — Native Local Acceptance Test Environment (`Phase R8.6`)
Delivered the container-free local PostgreSQL `18.7` + PostgREST `16.5` acceptance suite (`package.json` `testenv:*`, `postgrest:*`, `worker:test`, `sealer:test`, `test:acceptance*`, `test:e2e*`), deterministic synthetic organizations, 15 dev personas (`/dev/login` strictly barred in production), Playwright browser isolation tests (`pw-001`–`pw-004`, `scanner-leak`), direct PostgREST tests, and operational guides ([native-environment.md](../testing/native-environment.md), [product-owner-guide.md](../testing/product-owner-guide.md), [authorization-acceptance-matrix.md](../testing/authorization-acceptance-matrix.md), [feature-test-template.md](../testing/feature-test-template.md)).

### Stage 4 — Post-Review Hardening (`P0`–`P7`, `P9`), Baseline Normalization & Governance ADRs (`0032`, `0034`–`0036`)
- **Code-review security fixes (`P0`–`P7`):** Constant-time `DUMMY_HASH` login parity, allowlisted error surface (`errors.ts`), dedicated `iam.step_up_attempt` throttle (`actions/step-up-throttle.test.ts`), OAuth step-up user/session binding, fail-closed Entra tenant checks & `APP_BASE_URL` redirect pinning, controller contract inventory ([controller-http-contract-inventory.md](../review/controller-http-contract-inventory.md)), injectable test clock for step-up expiry, normalized `92 days` break-glass cadence, blocking Gitleaks CI scan, and E2E server readiness checks.
- **Technical Audit Separation & Baseline Normalization (`P9` & `ADR-0032`):** Renamed technical audit schema `audit` → `audit_trail` across `db/src/`, `apps/web/app/audit_trail/`, and all pre-production migrations (reserving `audit` for Maritime Company Audit); normalized history into **20** verified migrations tracked by `db/migrations.lock.json` and `docs/review/production-baseline-preview.lock.json`; established `.github/workflows/baseline-freeze.yml` (`db/scripts/freeze-baseline.ts`) while keeping `FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`.
- **Governance & Directory Expansions (`ADR-0034`–`0036`):** Banned legacy `serial` (`db/scripts/lint-schema.ts`); enabled internal `ltree` org-chart reporting visibility (`ADR-0035` DB/API/pgTAP done, web UI pending); implemented `ADR-0036` Phases 1–2 (single active `org_admin` per company via `org_membership_single_admin_ex`, delegated `/company` self-service portal with `/step-up`, `iam.user_contact`, `party.organization_address`, and company registration `/admin/organizations/new`; Phase 3 survey contact integration merged into `ADR-0029` Phase 1).

---

## 4. Explicit Open Production Assurance Gates (`OPEN_PRODUCTION_GATE`)

All code/database gates `R0`–`R8`, `R8.6`, and `P0`–`P7`/`P9` are closed on the prototype baseline, **separate from production deployment readiness**. The following external/human prerequisites remain explicitly **OPEN** (`OPEN_PRODUCTION_GATE` — **coding agents cannot self-approve these** and **agents must not self-certify** them):

1. **Two-Human Security Review:** Required `security-review` label and two distinct human reviewers approving pending security ADRs (`0012`, `0013`, `0017`–`0027`) and all regulated DB migrations (`db/migrations/`).
2. **External Penetration Testing:** Independent accredited security assessment against staging/production-equivalent deployment.
3. **Production Microsoft Entra Validation:** Live tenant SSO, `MMS.User` role assignment, and deprovisioning sync verification against Azure AD / Entra ID.
4. **Production Key Vault / HSM & Secret Management Validation:** Cloud key custody (`MMS_JWT_PRIVATE_KEY`, WORM verification keys, OAuth/session secrets) verified outside `.testdata/`.
5. **Real Immutable WORM Audit Storage Validation:** Live Azure Immutable Blob Storage (time-based retention lock) write + readback verification (local/mock adapters do not satisfy production compliance).
6. **Production Disaster Recovery & Restore Drill Verification:** End-to-end backup, isolated restore, `db:verify`, and `audit_trail` ↔ WORM reconciliation evidence stored per operations SOP.
7. **Physical / Runtime Workload Separation Verification:** Live deployment proof isolating `web` (`server.ts`), `worker` (`worker.ts`), `audit_sealer` (`sealer.ts`), and `auth_gateway` credentials across separate staging/production hosts/containers.
8. **Baseline Freeze Execution (`ADR-0032`):** One-way execution of `.github/workflows/baseline-freeze.yml` in protected `production-release` environment producing `db/production-baseline.lock.json`.

---

## 5. Active Forward Roadmap & Remaining Backlog (`Stage 5`: `P8`, `R9`–`R10`, `Gate F`)

0. **Completed Domain Plan — [ADR-0046 Plan Approval Management Plan](plan-approval-plan.md):** Implemented end-to-end across `pa` schema, `api/53`–`57` RPCs/views, regulated `api.pa_letter_issue`, RML2PDF worker renderer, TOCA `plan_appraisal` gate, `/plan-approval` UI, and `/ships/:id?view=approved_plans`.
1. **Active Approved Domain Plan — [ADR-0029 Unified Survey Lifecycle Plan](adr-0029-survey-lifecycle-plan.md):**
   - *Phase 1:* `survey.survey_request` amend/recall/cancel, `row_version` optimistic locking, ADR-0036 contact prefill, `survey_request_updated_email`.
   - *Phase 2–5:* Expand `survey.job` to all 6 job streams (`survey`, `audit`, `mc_testing`, `newbuilding`, `pac`, `manual_support`), `'survey_job'` attachments, triage-time dual Lead + Reviewer assignment & co-participant SoD, `manual_support` staged document-backed exceptions, `attendance_record`, `finding_comment` postponement/closure, billing milestones, and routed `int_mts` / `int_plan` roles (`H-15` / `H-16`).
2. **Remaining R9 Domain & Authorization Specifications (Awaiting ADR Review):**
   - [ADR-0028](../adr/0028-canonical-party-and-vessel-identity.md) (`R9.1`): Canonical party/vessel IMO checksum on `fleet.ship`, temporal name/flag history, entity merges.
   - [ADR-0030](../adr/0030-maritime-qualifications-authorizations-and-controlled-certificates.md) (`R9.3`, `R9.5`, `R9.6`): Extended statutory surveyor authorizations, controlled certificate signing, and notation history on existing `qual.*` / `core.*` / `fleet.*` tables.
   - [ADR-0035](../adr/0035-org-chart-reporting-visibility.md): Web UI views over implemented `api.org_chart_*` RPCs.
3. **Operational & Cleanup Backlog (`P8`, `ADR-0024`, residual polish):**
   - **`P8` Operational Assurance (`PRODUCTION_ASSURANCE_GAP`):** Classify/wire runtime ownership, legal holds, and outage recovery for `audit_trail/{retention,crypto-shredder,log-forwarder}.ts` (`WebhookAlertSink`/SIEM, overdue alerts, crash drills).
   - **Upload reconciliation & idempotent finalize (`ADR-0023`):** Quarantine storage ↔ `core.upload` orphan report and idempotent `handlers-finalize.ts` replay.
   - **Idempotency keys & residual error cleanup (`ADR-0024`):** Persisted `Idempotency-Key` replay semantics; remove remaining `err.message?.includes(...)` fallbacks; align `loginPassword` `stepUpAt` (`ADR-0019` §7 / `P2.1`) and Chromium `'--no-sandbox'` (`P5.1`); implement `C4` prior-release upgrade fixture once `FIRST_PRODUCTION_BASELINE` is frozen (`ADR-0010` / `R8.2`).
4. **Final Adversarial Gate (`R10` / `Gate F`):** Comprehensive adversarial acceptance & security verification across all R9 domain modules prior to production baseline freeze.

---

## 6. Master Traceability Matrix

| Stream / Phase | Scope | Governing Docs & ADRs | Primary Code & Schema Artifacts | Verification Evidence | Status |
|---|---|---|---|---|---|
| **F-01..F-04, O-01, A-01..A-03** | Monorepo, Remix 3.5.0, pgschema 1.14.1, org/authority, Tier-1 audit | `ADR-0001`..`0011`, [control-matrix.md](../compliance/control-matrix.md) | `package.json`, `db/bootstrap/`, `db/src/{private,core,party,audit_trail}/` | `npm run check`, `npm run db:spike`, `db/tests/completeness.sql` | **Done** |
| **I-01..I-10** | IAM, Entra OIDC, OAuth, password/MFA, 79-rule RLS matrix | `ADR-0004`, `0005`, `0019`, `0035` | `db/src/{iam,auth}/`, `apps/web/app/auth/`, `packages/totp/` | `db/tests/{iam,auth,authority,rls_matrix,org_chart}.sql` | **Done** |
| **S-01..S-04** | SLICE-01 vessel/DOC survey request intake, triage & uploads | [survey-request.md](../domain/survey-request.md), `ADR-0023` | `db/src/{fleet,survey}/`, `apps/web/app/actions/{requests,triage,uploads}/` | `db/tests/survey_request.sql`, `survey.test.ts`, `uploads.test.ts` | **Done** |
| **H-01..H-14** | WORM sealing, reconciler, retention/shredding, Entra sync, scanner, break-glass, worker/sealer split, proposals, quals | `ADR-0012`..`0022`, `0027`, `0034` | `apps/web/app/{audit_trail,jobs,storage}/`, `db/src/qual/` | `sealer.test.ts`, `entra-sync.test.ts`, `r7-*.test.ts`, `db/tests/break_glass.sql` | **Done** *(security-review & `P8` runtime pending)* |
| **R1–R8 & P0–P7, P9** | Security rectification, typed BFF/PGRST boundaries, SoD, CI pins, `audit_trail` rename, 20-migration preview | `ADR-0017`..`0027`, `0032`, [authorization-matrix.md](../security/authorization-matrix.md) | `packages/pgrst-client/`, `apps/web/app/actions/{errors,context,validation}.ts`, `db/scripts/` | `npm run db:check`, `npm run db:verify`, `npm run check`, `npm run doctor` | **Done** *(Gate E external review open)* |
| **R8.6** | Native PG 18.7 + PostgREST 16.5 testenv, fixtures, E2E suites | [native-environment.md](../testing/native-environment.md), [product-owner-guide.md](../testing/product-owner-guide.md) | `scripts/testenv-*.ts`, `.env.test.example`, `tests/acceptance/`, `tests/e2e/` | `npm run testenv:check`, `npm run test:e2e`, `npm run test:acceptance` | **Done** |
| **ADR-0036 (Phases 1–2)** | Single `org_admin`, company addresses/contacts, `/company` portal | `ADR-0036` | `db/src/api/31_company_members_and_contacts.sql`, `actions/{company,admin/organizations}/` | `db/tests/company_external_users.sql`, `company-members.test.ts`, `organizations.test.ts` | **Done** *(Phase 3 → ADR-0029)* |
| **R9 (`ADR-0028`..`0030`), `H-15/16`, `P8`, `R10`** | Request amend/recall/cancel, 6 job streams, triage reviewer SoD, `manual_support`, canonical vessel/party, certs, `P8` operationalization, final adversarial gate | [adr-0029-survey-lifecycle-plan.md](adr-0029-survey-lifecycle-plan.md), `ADR-0028`, `ADR-0030` | Planned in `db/src/{fleet,survey,qual,api}/`, `apps/web/` | Planned per phase gates | **Open / Active** |
