# MMS Verified Refactoring Implementation Plan (2026-12)

| Item | Value |
|---|---|
| Repository | `hero100era/mms` |
| Baseline commit | `798d6107db378fce00061fa9de684359e350e534` (`origin/main`) |
| Verification date | 2026-12-23 |
| Status | Verified against live codebase; replaces unverified draft review plan |

---

## 1. Critical Verification of External Review Plan

Every finding and proposed task from the external review's `implementation_plan.md` was audited directly against `798d610`. Below is the explicit **Accept / Modify / Reject** decision matrix with live evidence.

| Plan ID | Finding / Task | Verdict | Verified Evidence & Engineering Rationale |
|---|---|---|---|
| **P0-T1** | Refactor metrics script (`scripts/refactor-metrics.ts`) | **ACCEPT (Modified)** | Reproducible exit-gate metrics are valuable. Exact baseline counts on `798d610` differ slightly from the review: `CAPABILITY_ROLES` is referenced in **1** non-test file (not 5), `as any` is **33** (not 31), `*_ROLES` constants is **43** (not 47), `mutationProtocolResponse` is **90** (not 106), and `db/src` SQL files ≥80 KB is **4** (`db/src/core/main.sql` at 97 KB was missed). |
| **P0-T2 — Omitted per user review (internal links use typed `routes.*.href()` and public/auth paths are covered by `public-paths.test.ts`)
| **P0-T3** | Retire stale refactor docs (`REFACTOR_NOTES.md`, `architecture-and-refactor.md`, `docs/README.md`) | **ACCEPT** | Verified: `docs/review/REFACTOR_NOTES.md` still references missing `refactor_implementation_plan.md`, `survey-pages.tsx`, and `admin-pages.tsx`. |
| **P1-T1** | `defineCommand` mutation helper (`apps/web/app/lib/command.ts`) | **ACCEPT** | Verified: 3 near-identical `handleMutation` copies (`flag-delegations`, `flag-operations`, `retroactive-requirements`) plus 90× `mutationProtocolResponse` boilerplate. |
| **P1-T2** | `loadPage` + `DegradedBanner` (`apps/web/app/lib/load.ts`) | **ACCEPT** | Verified: `actions/soft-load.ts` already exists (`softLoad` + `formatDegradedBanner`) but is used only 9 times vs 135 silent `.catch(() => []/null)`. Wrapping into `loadPage` + `<DegradedBanner />` enables parallel reads + visible degradation. |
| **P1-T3** | Capability check in BFF (`capabilities.ts`, `requireCapability`, parity test) | **ACCEPT (Modified)** | (1) `auth/capabilities.ts` **already** exports `hasCapability(role, capability)` — export `can = hasCapability` alias rather than duplicating logic, and add `requireCapability(context, capability)` to `actions/context.ts`. (2) **Verified seed mismatch**: `CAPABILITY_ROLES` includes `job.write` and `job.assign`, which are absent from `db/seed/020_iam_reference.sql`. Add those two capability definitions to `020_iam_reference.sql` so DB and BFF are genuinely single-source and the parity test passes. |
| **P1-T4** | Single formatting module (`lib/format/date.ts`, `lib/format/status.ts`) | **ACCEPT** | Verified: 10 duplicate date helper functions across 8 files, 3 `statusBadgeStyle` copies, and `Date.parse(\`${d}T00:00:00Z\`)` in `report-sections.tsx:2788,2981`. |
| **P1-T5** | Shared parameter parsers (`lib/parse/tab.ts`, `validation.ts#optionalNumber`) | **ACCEPT** | Verified: 4 `parseTab` copies and 3 `parseOptionalNumber` copies with divergent signatures. |
| **P2-T1** | Wire `utc_offset_minutes` end-to-end (MR-2) | **ACCEPT (Modified)** | **Verified real defect**: `jobs/controller.tsx:440` reads `utc_offset_minutes` and already passes `p_attended_local_date: explicitLocalDate ?? parsedTo.localDate` to `api.job_attendance_add` (which already accepts 9 args including `date`). However, `jobs/pages/detail.tsx:2375` never emits `utc_offset_minutes`, so offset always defaults to 0 (UTC). **Strict CSP requirement**: must populate via external client module (zero inline JS). Require `utc_offset_minutes` on attendance submit and update attendance test fixtures + add unit tests. |
| **P2-T2** | Eliminate silent `.catch(() => [])` / `.catch(() => null)` (MR-1) | **ACCEPT (Modified)** | Verified: 119 `.catch(() => [])` + 16 `.catch(() => null)` = 135 silent catches in `apps/web/app/actions/**`. Convert all read catches to `loadPage`/`softLoad` and render `<DegradedBanner />` on affected pages. Preserve non-read/mutation error handling if encountered. |
| **P3-T1..T12** | Migrate controllers to `defineCommand` + `loaders.ts` / `commands.ts` | **ACCEPT** | Eliminate DU-1 (`handleMutation` ×3), DU-3 (`parseTab` ×4), DU-4 (`parseOptionalNumber` ×3), and decompose oversized controllers while keeping all HTTP contracts and existing tests intact. |
| **P4-T1..T4** | God-file UI decomposition (`report-sections.tsx`, `jobs/pages/detail.tsx`, `checklist-templates/pages/index.tsx`, `flag-delegations/pages/index.tsx`, `ships/pages/detail.tsx`) | **ACCEPT** | Strangler-pattern extraction into focused section/tab modules with barrel re-exports keeps rendered HTML identical while removing >1,000-line monoliths. |
| **P5-T1** | Parallelise independent serial `await client…` reads (PF-1) | **ACCEPT** | Merge independent serial reads into `loadPage` / `Promise.all`; annotate genuinely dependent serial reads with explicit comments. |
| **P5-T2** | Keyset pagination (`selectPage`) for capped lists (PF-2) | **ACCEPT (Modified)** | Add `selectPage` to `PgrstClient` with unit tests, and apply `?cursor=` pagination to genuine truncated table views (`admin/qualifications`, `training` monitoring/remedial lists) without breaking `<select>` dropdown pickers that need full option lists. |
| **P5-T3** | Session I/O reduction (PF-3) | **REJECT (Already Implemented)** | **Verified stale**: `auth/gateway-client.ts` already defaults pool max to `20` via `MMS_AUTH_POOL_MAX`; `auth/session-storage.ts` already throttles `auth.session_touch` (60s), already skips `auth.session_read` in `save()` for unmodified loaded sessions (`P-3`), and already calls `auth.session_establish` (`C-8`) atomically. No changes needed. |
| **P6-T1** | Split oversized SQL files (ST-4) | **ACCEPT (Modified)** | Verified `db/scripts/lib.ts` loads `db/src/<schema>/*.sql` in lexical `.sort()` order. Split `api/47_job_reports.sql` (206 KB), `api/60_proposals_and_qualifications.sql` (174 KB), and `private/47_job_reports.sql` (149 KB) into <80 KB units with zero `pgschema` DDL diff. Keep `db/src/core/main.sql` intact or split only if zero DDL diff is guaranteed. |
| **P6-T2** | Adopt `private.assert_capability` in qualification module (ST-3) | **ACCEPT (Modified)** | Verified `private.assert_capability` exists in `db/src/private/20_caller_and_scope.sql` but has **0** call sites in `db/src/api/*.sql` (review claimed 2), while `api/60_proposals_and_qualifications.sql` has **8** inline `v_role not in (...)` checks. Map each identical role list to `iam.capability` + `private.assert_capability(...)` and verify zero regressions in `db:check` and `db:test`. |
| **P6-T3** | Generate `packages/pgrst-client` types (`gen-pgrst-types.ts`) | **MODIFY → Schema-to-TS Drift Verifier** | **Critical flaw in original proposal**: `packages/pgrst-client/src/types/{rpcs,views}.ts` contains rich hand-authored literal union types (`JobType`, `AttendanceMode`, etc.) and typed JSONB payload interfaces (`StaffMatrixPayload`, `TrainingPlanDetail`, `OrgChartUnitNode`) that `pg_proc`/`pg_attribute` only expose as `text`/`jsonb`. Overwriting them from `pg_proc` would destroy type safety and break `typecheck`. Instead, implement `scripts/check-pgrst-types.ts` (`npm run check:types-fresh`) to verify live DB `api.*` RPCs/params/views against `pgrst-client` TypeScript declarations without erasing union/JSONB precision. |
| **P7-T1** | Rename plan-ID test files (MR-4) | **ACCEPT** | Rename `r4-*`, `r5-*`, `r6-*`, `r7-*` test files via `git mv` and update explicit lists in `scripts/run-web-tests.ts` so test count stays identical. |
| **P7-T2** | Remove `as any` in non-test code (MR-3) | **ACCEPT** | Replace `as any` (baseline 33) with proper type guards and typed context accessors to reach ≤5 justified casts. |
| **P7-T3** | Architecture documentation refresh | **ACCEPT** | Update `docs/architecture/architecture-and-refactor.md` with final structure and verified post-refactor metrics. |

---

## 2. Verified Baseline Metrics (`798d610`)

| Metric | Baseline (`798d610`) | Target |
|---|---:|---:|
| `.catch(() => [])` + `.catch(() => null)` in `apps/web/app/actions/**` | 119 + 16 = 135 | 0 |
| `function handleMutation` / `function parseTab` / `function parseOptionalNumber` | 3 / 4 / 3 | 0 / 0 / 0 |
| Duplicate date-format helpers (`fmtDate`/`formatDate*`/`fmtDateTime`) | 10 | 1 shared module (`lib/format/date.ts`) |
| `function statusBadgeStyle` copies | 3 | 0 (shared `lib/format/status.ts`) |
| Non-test `.ts`/`.tsx` files > 1,000 lines in `apps/web/app` | 8 | 0 |
| `as any` in non-test `apps/web/app` | 33 | ≤ 5 (documented) |
| `db/src/api/` + `db/src/private/` SQL files > 80 KB | 3 | 0 |
| `private.assert_capability` call sites in `db/src/api/` | 0 | ≥ 8 (qualification module migrated) |
| `utc_offset_minutes` emitted by attendance form & required server-side | No | Yes (CSP-clean) |

---

## 3. Execution Order

1. **P0 — Guard Rails**: `scripts/refactor-metrics.ts` + test, `apps/web/app/routes-contract.test.ts` + snapshot, retire stale docs.
2. **P1 — Shared Primitives**: `lib/command.ts`, `lib/load.ts` + `DegradedBanner`, `auth/capabilities.ts` (`can`, `requireCapability`, parity test + `job.write`/`job.assign` seed sync), `lib/format/{date,status}.ts`, `lib/parse/tab.ts` + `validation.ts#optionalNumber`.
3. **P2 — Correctness**: Wire `utc_offset_minutes` end-to-end (CSP-clean client module + required server check + tests); eliminate all 135 silent `.catch(() => []/null)` calls in `actions/**` with `loadPage`/`softLoad` + `<DegradedBanner />`.
4. **P3 — Controller Decomposition**: Migrate controllers to `defineCommand`, `loaders.ts`, `commands.ts`, and P1 helpers (`flag-operations`, `admin/flag-delegations`, `admin/retroactive-requirements`, `admin/class-notations`, `admin/training-catalog`, `admin/org-units`, `admin/organizations`, `admin/qualifications`, `requests`, `jobs`, `jobs/report`, `training`, `ships`).
5. **P4 — God-File UI Decomposition**: Split `report-sections.tsx`, `jobs/pages/detail.tsx`, `admin/checklist-templates/pages/index.tsx`, `admin/flag-delegations/pages/index.tsx`, and `ships/pages/detail.tsx` into <1,000-line modules with barrel re-exports.
6. **P5 — Performance**: Parallelise remaining serial independent reads (PF-1); add `PgrstClient#selectPage` keyset pagination and wire to truncated list tables (PF-2). *(PF-3 skipped — already implemented.)*
7. **P6 — Database & Contract Drift**: Split `api/47_job_reports.sql`, `api/60_proposals_and_qualifications.sql`, `private/47_job_reports.sql` (zero `db:plan` diff); adopt `private.assert_capability` in qualification RPCs; add `scripts/check-pgrst-types.ts` schema-to-TS drift verifier.
8. **P7 — Hygiene & Docs**: Rename plan-ID test files (updating `scripts/run-web-tests.ts`), eliminate `as any` to ≤5, refresh `docs/architecture/architecture-and-refactor.md`, run full verification suite, and generate final verified patch.
