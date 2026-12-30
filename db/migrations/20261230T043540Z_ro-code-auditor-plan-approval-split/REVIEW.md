# Migration review: 20261230T043540Z_ro-code-auditor-plan-approval-split

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary

- Updates `private.user_has_active_qualification`, `api.survey_jobs` (`has_plan_approve`), and `api.staff_qualifications` so RO Code Appendix 2 Plan Approval rows (`PA_2A`–`PA_2L`) satisfy `plan.drawing.approve` and Lead (`L`) surveyors / Plan Approval (`PA_*`) staff satisfy `mts.report.technical_review` and `mts.condition_of_class.approve` while keeping legacy `PLAN_APP` / `MTS_REV` compatibility.
- Seeds deactivate coarse `PLAN_APP` and `MTS_REV` matrix rows (`active = false`) so only dedicated Auditor (`ISM`, `ISPS`, `MLC`) and Plan Approval (`PA_2A`–`PA_2L`) rows appear in active UIs.

## Rollback / Forward-fix strategy

Forward-fix only: revert the function definitions via a follow-up migration and re-enable `PLAN_APP` / `MTS_REV` in `db/seed/010_core_reference.sql` if needed.

## Destructive changes

None.
