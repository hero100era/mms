# Migration review: 20261225T135924Z_survey-request-triage-drop-four-eyes

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. This migration only updates `private.explain_authority` and `private.survey_request_triage_transition` via `CREATE OR REPLACE FUNCTION` to remove the `creator_cannot_approve` four-eyes block on `survey.request.triage`.

## Regulated-Data & Compliance Rationale

- Survey request intake/triage is an administrative contract/resource-review step (ISO 9001 §8.2.3, ISO/IEC 17020 §7.1.5) that only spawns an unassigned `survey.job`.
- Technical and certification four-eyes controls remain enforced downstream: `class_admission_approve_scope` (for TOCA/Class Admission), `api.job_assign` (`lead_user_id <> reviewer_user_id`, `creator_cannot_review`), and `private.assert_release_sod` (`reviewed_by / released_by / countersigned_by <> prepared_by`).
- Removing `creator_cannot_approve` from triage also unblocks `api.class_admission_create_survey_request(..., p_auto_accept => true)` and single-coordinator station intake.

## Rollback / Forward-Fix Strategy

- **Forward-fix preferred**: Re-introduce or refine triage checks via a follow-up `CREATE OR REPLACE FUNCTION` migration if needed.
- **Database rollback (if needed)**: Restore `private.explain_authority` and `private.survey_request_triage_transition` to their prior definitions from commit `9dddec0`.
