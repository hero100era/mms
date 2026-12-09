-- Qualification and theoretical training catalog reference data.
-- Cards H-14, H-15, H-16 & RO Code Part 2 §3 / Appendix 1 / ADR-0030.

insert into qual.qualification (
  code, name, job_family, category, validity_months, monitoring_interval_months, min_practical_count, is_statutory, description
) values
  ('survey.report.release', 'Survey Report Release Qualification', 'survey', 'role_signoff', 36, 24, 3, true, 'Qualification required to release survey reports'),
  ('survey.report.countersign', 'Survey Report Countersign Qualification', 'survey', 'role_signoff', 36, 24, 5, true, 'Qualification required to countersign survey reports'),
  ('audit_trail.report.release', 'Audit Report Release Qualification', 'audit', 'role_signoff', 36, 24, 3, true, 'Qualification required to release audit reports'),
  ('mts.report.technical_review', 'MTS Technical Review Qualification', 'mts', 'role_signoff', 36, null, 2, false, 'Qualification required for MTS technical review'),
  ('mts.condition_of_class.approve', 'MTS Condition of Class Approval Qualification', 'mts', 'role_signoff', 36, null, 3, false, 'Qualification required to approve conditions of class'),
  ('plan.drawing.approve', 'Plan Drawing Approval Qualification', 'plan', 'plan_approval', 36, 24, 3, true, 'Qualification required to approve plan drawings'),
  ('scope.hull_machinery', 'Hull & Machinery Periodical Survey', 'survey', 'survey_scope', 36, 24, 4, false, 'RO Code Appendix 1 core hull and machinery classification surveys'),
  ('scope.solas_statutory', 'SOLAS Statutory Survey (SAFCON/SAFEQ/SAFRAD)', 'survey', 'survey_scope', 36, 24, 4, true, 'SOLAS statutory safety construction, equipment, and radio surveys'),
  ('scope.marpol_statutory', 'MARPOL Statutory Survey (Annex I/IV/V/VI)', 'survey', 'survey_scope', 36, 24, 3, true, 'MARPOL pollution prevention statutory surveys'),
  ('scope.load_line', 'International Load Line Survey (ILLC 1966)', 'survey', 'survey_scope', 36, 24, 2, true, 'International Convention on Load Lines statutory survey'),
  ('scope.ism_lead_auditor', 'ISM Code Lead Auditor', 'audit', 'audit_scheme', 36, 24, 4, true, 'ISM Code DOC and SMC lead auditing competence'),
  ('scope.isps_auditor', 'ISPS Code Auditor', 'audit', 'audit_scheme', 36, 24, 3, true, 'ISPS Code ship security verification and auditing'),
  ('scope.mlc_inspector', 'MLC 2006 Inspector', 'audit', 'audit_scheme', 36, 24, 3, true, 'Maritime Labour Convention 2006 inspection qualification'),
  ('vessel.oil_tanker_esp', 'Oil Tanker (ESP) Specialist', 'survey', 'vessel_type', 36, 24, 3, true, 'Enhanced Survey Programme (ESP) competence for oil tankers'),
  ('vessel.bulk_carrier_esp', 'Bulk Carrier (ESP) Specialist', 'survey', 'vessel_type', 36, 24, 3, true, 'Enhanced Survey Programme (ESP) competence for bulk carriers'),
  ('vessel.passenger_ship', 'Passenger Ship Specialist', 'survey', 'vessel_type', 36, 24, 3, true, 'Passenger ship safety survey competence (SOLAS Chapter II-1/II-2/III)')
on conflict (code) do update
  set name = excluded.name,
      job_family = excluded.job_family,
      category = excluded.category,
      validity_months = excluded.validity_months,
      monitoring_interval_months = excluded.monitoring_interval_months,
      min_practical_count = excluded.min_practical_count,
      is_statutory = excluded.is_statutory,
      description = excluded.description;

insert into qual.qualification_action (qualification_code, action_code) values
  ('survey.report.release', 'survey.report.release'),
  ('survey.report.countersign', 'survey.report.countersign'),
  ('audit_trail.report.release', 'audit_trail.report.release'),
  ('mts.report.technical_review', 'mts.report.technical_review'),
  ('mts.condition_of_class.approve', 'mts.condition_of_class.approve'),
  ('plan.drawing.approve', 'plan.drawing.approve')
on conflict (qualification_code, action_code) do nothing;

insert into qual.training_course (
  code, title, training_kind, delivery_mode, duration_hours, passing_score, validity_months, description
) values
  ('TRN-RO-CORE', 'RO Code & Class Rules Foundation', 'theoretical', 'classroom', 24.00, 80.00, 36, 'IMO RO Code Part 2, IACS PR 7, impartiality, and statutory survey fundamentals'),
  ('TRN-SOLAS-THEORY', 'SOLAS Statutory Survey Theory (SAFCON/SAFEQ/SAFRAD)', 'theoretical', 'classroom', 32.00, 80.00, 36, 'SOLAS structural fire protection, lifesaving appliances, and GMDSS survey requirements'),
  ('TRN-MARPOL-THEORY', 'MARPOL Annex I-VI Statutory Theory', 'theoretical', 'classroom', 24.00, 80.00, 36, 'MARPOL IOPP, sewage, garbage, NOx/SOx, and EEXI/CII verification'),
  ('TRN-ESP-THEORY', 'IACS ESP Code — Oil Tankers & Bulk Carriers', 'theoretical', 'blended', 16.00, 80.00, 36, 'Enhanced Survey Programme thickness measurement, close-up survey, and structural assessment'),
  ('TRN-ISM-LEAD-THEORY', 'ISM Code Lead Auditor Theoretical Course', 'theoretical', 'classroom', 40.00, 80.00, 36, 'ISM Code, ISO 19011 auditing techniques, DOC/SMC verification, and non-conformity grading'),
  ('TRN-ANNUAL-REFRESHER', 'Annual IMO & IACS Regulatory Update Refresher', 'refresher', 'elearning', 8.00, 75.00, 12, 'Annual mandatory update on new IMO resolutions, SOLAS/MARPOL amendments, and IACS URs')
on conflict (code) do update
  set title = excluded.title,
      training_kind = excluded.training_kind,
      delivery_mode = excluded.delivery_mode,
      duration_hours = excluded.duration_hours,
      passing_score = excluded.passing_score,
      validity_months = excluded.validity_months,
      description = excluded.description;

insert into qual.qualification_prerequisite (qualification_code, course_id, is_refresher)
select v.qual_code, c.id, v.is_refresher
  from (values
    ('survey.report.release', 'TRN-RO-CORE', false),
    ('survey.report.release', 'TRN-ANNUAL-REFRESHER', true),
    ('scope.solas_statutory', 'TRN-SOLAS-THEORY', false),
    ('scope.marpol_statutory', 'TRN-MARPOL-THEORY', false),
    ('vessel.oil_tanker_esp', 'TRN-ESP-THEORY', false),
    ('vessel.bulk_carrier_esp', 'TRN-ESP-THEORY', false),
    ('scope.ism_lead_auditor', 'TRN-ISM-LEAD-THEORY', false),
    ('scope.ism_lead_auditor', 'TRN-ANNUAL-REFRESHER', true)
  ) as v(qual_code, course_code, is_refresher)
  join qual.training_course c on c.code = v.course_code
on conflict (qualification_code, course_id) do update
  set is_refresher = excluded.is_refresher;

-- Phase 5: RO Code Appendix 2 Theoretical (T) and Practical (P) Training Modules
insert into qual.training_module (
  code, module_type, title, description, ro_code_ref, is_general, min_exam_score, min_practical_count
) values
  ('TM-GEN-RO', 'T', 'General RO Code, QMS & Impartiality', 'Mandatory onboarding module covering IMO RO Code Part 2, impartiality, ethics, survey procedures, and H&S', 'RO Code App. 2 §3.1', true, 80.00, 0),
  ('TM-CLS-HULL', 'T', 'Classification Hull & Machinery Theory', 'Core hull structure, machinery, materials, and periodical class survey theory', 'RO Code App. 2 §3.2', false, 80.00, 0),
  ('TM-CLS-ESP', 'T', 'Enhanced Survey Programme (ESP) Theory', 'Thickness measurement, close-up surveys, and structural evaluation for tankers and bulk carriers', 'RO Code App. 2 §3.2', false, 80.00, 0),
  ('TM-STAT-SOLAS', 'T', 'SOLAS Statutory Survey Theory', 'SOLAS Safety Construction, Safety Equipment, Safety Radio, and Load Line statutory survey theory', 'RO Code App. 2 §3.2', false, 80.00, 0),
  ('TM-STAT-MARPOL', 'T', 'MARPOL & Environmental Statutory Theory', 'MARPOL Annex I-VI, BWM, and AFS pollution prevention statutory survey theory', 'RO Code App. 2 §3.2', false, 80.00, 0),
  ('PM-CLS-HULL', 'P', 'Classification Hull & Machinery Practical', 'Supervised on-board classification hull and machinery surveys witnessed by an L-level Tutor', 'RO Code App. 2 §3.3', false, 0.00, 2),
  ('PM-CLS-ESP', 'P', 'Enhanced Survey Programme (ESP) Practical', 'Supervised ESP close-up and thickness measurement surveys on tankers/bulk carriers', 'RO Code App. 2 §3.3', false, 0.00, 2),
  ('PM-STAT-SOLAS', 'P', 'SOLAS & Load Line Practical', 'Supervised statutory SOLAS (SC/SE/SR/PSS) and Load Line surveys witnessed by a Tutor', 'RO Code App. 2 §3.3', false, 0.00, 2),
  ('PM-STAT-MARPOL', 'P', 'MARPOL & Environmental Practical', 'Supervised statutory MARPOL (IOPP/ISPP/IAPP/BWM/AFS) surveys witnessed by a Tutor', 'RO Code App. 2 §3.3', false, 0.00, 1)
on conflict (code) do update set
  module_type = excluded.module_type,
  title = excluded.title,
  description = excluded.description,
  ro_code_ref = excluded.ro_code_ref,
  is_general = excluded.is_general,
  min_exam_score = excluded.min_exam_score,
  min_practical_count = excluded.min_practical_count;

insert into qual.module_course_map (module_code, course_code, is_mandatory) values
  ('TM-GEN-RO', 'TRN-RO-CORE', true),
  ('TM-CLS-HULL', 'TRN-RO-CORE', true),
  ('TM-CLS-ESP', 'TRN-ESP-THEORY', true),
  ('TM-STAT-SOLAS', 'TRN-SOLAS-THEORY', true),
  ('TM-STAT-MARPOL', 'TRN-MARPOL-THEORY', true)
on conflict (module_code, course_code) do update set
  is_mandatory = excluded.is_mandatory;

insert into qual.matrix_row_module_map (row_code, module_code, min_target_level)
select v.row_code, v.module_code, 'Q'
  from (values
    ('GC', 'TM-CLS-HULL'), ('GC', 'PM-CLS-HULL'),
    ('CS', 'TM-CLS-HULL'), ('CS', 'PM-CLS-HULL'),
    ('BC', 'TM-CLS-HULL'), ('BC', 'TM-CLS-ESP'), ('BC', 'PM-CLS-ESP'),
    ('OT', 'TM-CLS-HULL'), ('OT', 'TM-CLS-ESP'), ('OT', 'PM-CLS-ESP'),
    ('CT', 'TM-CLS-HULL'), ('CT', 'TM-CLS-ESP'), ('CT', 'PM-CLS-ESP'),
    ('LG', 'TM-CLS-HULL'), ('LG', 'PM-CLS-HULL'),
    ('PS', 'TM-CLS-HULL'), ('PS', 'TM-STAT-SOLAS'), ('PS', 'PM-STAT-SOLAS'),
    ('LL', 'TM-STAT-SOLAS'), ('LL', 'PM-STAT-SOLAS'),
    ('SC', 'TM-STAT-SOLAS'), ('SC', 'PM-STAT-SOLAS'),
    ('SE', 'TM-STAT-SOLAS'), ('SE', 'PM-STAT-SOLAS'),
    ('SR', 'TM-STAT-SOLAS'), ('SR', 'PM-STAT-SOLAS'),
    ('PSS', 'TM-STAT-SOLAS'), ('PSS', 'PM-STAT-SOLAS'),
    ('IOPP', 'TM-STAT-MARPOL'), ('IOPP', 'PM-STAT-MARPOL'),
    ('ISPP', 'TM-STAT-MARPOL'), ('ISPP', 'PM-STAT-MARPOL'),
    ('IAPP', 'TM-STAT-MARPOL'), ('IAPP', 'PM-STAT-MARPOL'),
    ('BWM', 'TM-STAT-MARPOL'), ('BWM', 'PM-STAT-MARPOL'),
    ('AFS', 'TM-STAT-MARPOL'), ('AFS', 'PM-STAT-MARPOL')
  ) as v(row_code, module_code)
  join qual.matrix_row r on r.code = v.row_code
  join qual.training_module m on m.code = v.module_code
on conflict (row_code, module_code) do nothing;
