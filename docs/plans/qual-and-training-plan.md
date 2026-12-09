# Qualification, Theoretical/Practical Training & Activity Monitoring Plan (RO Code / ADR-0030)

## 1. Regulatory & Domain Foundations

This plan implements staff competence, training, and authorization management aligned with:
- **IMO RO Code (Res. MSC.349(92) / MEPC.237(65))**, Part 2 §3 (Resources: Qualification & Training) and Appendix 1 (Requirements for Training and Qualification of RO Technical Staff)
- **IACS Procedural Requirement No. 7 (PR 7)** — Training and Qualification of Survey and Plan Approval Staff
- **MMS ADR-0030** (Competence Authorizations), **ADR-0026** (Segregation of Duties), and **ADR-0007** (Tiered Audit Trail)

### Core Invariants
1. **Scope-Specific Competence:** Generic IT roles (`int_surveyor`, `int_auditor`) never suffice alone; qualifications are scoped by discipline/survey type, vessel type, and (where required) flag administration.
2. **Three-Pillar Evidence Chain:** Theoretical training → Supervised practical training → Formal qualification grant/renewal.
3. **Continual Maintenance:** Periodic witnessed activity monitoring (`is_monitor`) and regulatory refresher training maintain active status; overdue or non-conforming records suspend dispatch eligibility.
4. **Four-Eyes & Auditability:** Staff cannot self-verify training, self-sign practical logs, or self-grant/suspend/revoke qualifications. Every mutation is captured in `audit_trail`.

---

## 2. Phased Roadmap

### Phase 1 — Qualification Governance UI & Maritime Scope Taxonomy (Implemented)
- Extend `qual.qualification` with `category` (`role_signoff`, `survey_scope`, `vessel_type`, `audit_scheme`, `plan_approval`, `flag_authorization`), `validity_months`, `monitoring_interval_months`, `min_practical_count`, `is_statutory`, and `active`.
- Extend `qual.staff_qualification` with `status` (`active`, `suspended`, `revoked`), suspension metadata (`suspended_at`, `suspended_by`, `suspend_reason`), `vessel_type_codes`, and `flag_codes`.
- Update `private.user_has_active_qualification`, `private.assert_authority`, and `private.explain_authority` to require `status = 'active'`.
- Expose `api.staff_qualifications`, `api.staff_qualification_suspend`, and `api.staff_qualification_reinstate`.
- Build `/admin/qualifications` (`int_hr`, `int_compliance`) with Expiring Soon indicators, Grant/Suspend/Reinstate/Revoke forms, and `/training` qualification wallet for all internal staff.

### Phase 2 — Theoretical Training Catalog & Verified Training Records (Implemented)
- Add `qual.training_course` (theoretical, refresher, flag briefing, regulatory update courses), `qual.qualification_prerequisite`, and `qual.staff_training_record` (with four-eyes `verified_by <> user_id`).
- Expose `api.training_courses`, `api.staff_training_records`, `api.training_course_upsert`, `api.staff_training_record_submit`, and `api.staff_training_record_verify`.
- Build `/training` web UI for staff to log theoretical/refresher training, managers/HR/Compliance to verify or reject submissions (four-eyes), and HR/Compliance to maintain the course catalog.

### Phase 3 — Practical Training Logbook & Activity Monitoring (Implemented)
- Add `qual.practical_training_log` linked to `survey.job` (`job_id`, `survey_line_id`, `trainee_user_id`, `mentor_user_id`, `competency_rating`, `signed_off_at`, `mentor_user_id <> trainee_user_id`).
- Add `qual.activity_monitoring_record` for periodic witnessed field monitoring (`monitored_user_id`, `monitor_user_id`, `job_id`, `outcome`, `next_monitoring_due`, `report_document_id`).
- Wire Trainee & Monitor participant pickers and 1-click Practical Sign-Off / Monitoring Report actions directly into `/jobs/:id`.

### Phase 4 — Prerequisite-Gated Authorization, Flag Delegations & Audit Dossier (Implemented)
- Add `api.staff_qualification_readiness(p_user_id, p_qualification_code)` evaluating verified theoretical courses, signed practical logs, and monitoring currency before grant/renewal (with audited `int_compliance` lateral-hire override).
- Add `qual.flag_authorization` per ADR-0030 and upgrade `api.job_assignable_staff` / `private.assert_job_assignee_eligible` to enforce vessel-type, survey-scope, flag authorization, and monitoring currency.
- Add background expiry/monitoring reminder outbox job (`qual_expiry_reminder`) and printable **RO Code Surveyor Qualification & Training Dossier** export.
