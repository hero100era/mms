-- Qualification and theoretical training catalog reference data.
-- Cards H-14, H-15, H-16 & IMO RO Code (MSC.349(92) / MEPC.237(65)) Part 2 §3 / Appendix 1 & 2 / IACS PR 7 / ADR-0030.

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
  ('TRN-RO-CORE', 'RO Code, QMS & Class Rules Foundation', 'theoretical', 'classroom', 24.00, 80.00, 36, 'IMO RO Code Part 2, IACS PR 7, impartiality, ethics, H&S, and statutory survey fundamentals'),
  ('TRN-CLS-MACH', 'Marine Machinery, Boilers, Shafting & Electrical Systems', 'theoretical', 'classroom', 24.00, 80.00, 36, 'Propulsion, auxiliary machinery, pressure vessels, tailshafts, automation, and electrical installations'),
  ('TRN-NB-HULL', 'New Construction Hull, Welding & NDT Survey Theory', 'theoretical', 'classroom', 24.00, 80.00, 36, 'IACS UR Z23, shipbuilding quality standards, block assembly, welding procedures, and NDT witnessing'),
  ('TRN-NB-MACH', 'New Construction Machinery, Piping & Sea Trials Theory', 'theoretical', 'classroom', 16.00, 80.00, 36, 'Shop tests, installation verification, piping pressure tests, automation commissioning, and sea trials'),
  ('TRN-SOLAS-THEORY', 'SOLAS Statutory Survey Theory (SAFCON/SAFEQ/SAFRAD)', 'theoretical', 'classroom', 32.00, 80.00, 36, 'SOLAS structural fire protection, lifesaving appliances, GMDSS, dangerous goods, and IMSBC verification'),
  ('TRN-LL-TON', 'Load Line (ICLL 66/88) & Tonnage (ITC 1969) Theory', 'theoretical', 'blended', 12.00, 80.00, 36, 'Freeboard assignment, weathertight/watertight closing appliances, stability, and tonnage measurement'),
  ('TRN-MARPOL-THEORY', 'MARPOL Annex I-VI & Environmental Statutory Theory', 'theoretical', 'classroom', 24.00, 80.00, 36, 'MARPOL IOPP/ISPP/IAPP, EEXI/CII, BWM Convention, and AFS Convention statutory verification'),
  ('TRN-ESP-THEORY', 'IACS ESP Code — Oil Tankers, Bulk & Chemical Carriers', 'theoretical', 'blended', 16.00, 80.00, 36, 'Enhanced Survey Programme thickness measurement, close-up survey, and structural assessment'),
  ('TRN-IGC-IGF', 'Gas Carriers (IGC), Chemical Tankers (IBC/NLS) & IGF Code', 'theoretical', 'classroom', 24.00, 80.00, 36, 'Cargo containment, hazardous areas, gas detection, NLS/IBC, and low-flashpoint fuel systems'),
  ('TRN-PASS-HSC', 'Passenger Ships (PSS) & High-Speed Craft (HSC Code)', 'theoretical', 'classroom', 20.00, 80.00, 36, 'Safe Return to Port, subdivision/damage stability, passenger fire/LSA, and HSC Code surveys'),
  ('TRN-MODU-POLAR', 'Offshore Units (MODU), Polar Code & Specialized Craft', 'theoretical', 'blended', 16.00, 80.00, 36, 'MODU Code structural/jacking/DP systems, Polar Ship Certificate, and winterization requirements'),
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
    ('scope.load_line', 'TRN-LL-TON', false),
    ('vessel.oil_tanker_esp', 'TRN-ESP-THEORY', false),
    ('vessel.bulk_carrier_esp', 'TRN-ESP-THEORY', false),
    ('vessel.passenger_ship', 'TRN-PASS-HSC', false),
    ('scope.ism_lead_auditor', 'TRN-ISM-LEAD-THEORY', false),
    ('scope.ism_lead_auditor', 'TRN-ANNUAL-REFRESHER', true)
  ) as v(qual_code, course_code, is_refresher)
  join qual.training_course c on c.code = v.course_code
on conflict (qualification_code, course_id) do update
  set is_refresher = excluded.is_refresher;

-- =============================================================================
-- RO Code Appendix 2 & IACS PR 7 Theoretical (T) and Practical (P) Training Modules
-- =============================================================================
insert into qual.training_module (
  code, module_type, title, description, ro_code_ref, evaluation_criteria, is_general, min_exam_score, min_practical_count
) values
  -- General Onboarding Module (RO Code App. 2 §3.1 / IACS PR 7 §4-5)
  ('TM-GEN-RO', 'T', 'General RO Code, QMS & Impartiality',
   'Mandatory onboarding module covering IMO RO Code Part 2, IACS PR 7, QMS, impartiality, ethics, H&S, and survey reporting',
   'RO Code App. 2 §3.1 / IACS PR 7 §5', 'Written/online exam >= 80% + QMS case study', true, 80.00, 0),

  -- Core Classification: Hull & Machinery (In-Service)
  ('TM-CLS-HULL', 'T', 'Classification Hull Structure & Periodical Survey Theory',
   'Core hull structure, corrosion/coating assessment, materials, watertight integrity, and periodical class survey rules',
   'RO Code App. 2 §3.2 / IACS PR 7 §4', 'Written exam >= 80% covering structural defects & IACS UR Z7', false, 80.00, 0),
  ('PM-CLS-HULL', 'P', 'Classification Hull Periodical Survey Practical',
   'Supervised on-board classification hull annual/intermediate/special surveys witnessed by an L-level Tutor',
   'RO Code App. 2 §3.3 / IACS PR 7 §6-7', 'Tutor sign-off on >= 2 witnessed hull surveys & report drafting', false, 0.00, 2),
  ('TM-CLS-MACH', 'T', 'Classification Machinery & Electrical Installations Theory',
   'Main/auxiliary propulsion, piping, steering gear, automation, and marine electrical installations survey rules',
   'RO Code App. 2 §3.2 / IACS PR 7 §4', 'Written exam >= 80% covering machinery & electrical rules', false, 80.00, 0),
  ('PM-CLS-MACH', 'P', 'Classification Machinery & Electrical Practical',
   'Supervised machinery and electrical surveys including operational testing witnessed by a Tutor',
   'RO Code App. 2 §3.3 / IACS PR 7 §6-7', 'Tutor sign-off on >= 2 witnessed machinery surveys', false, 0.00, 2),

  -- New Construction (Column-specific: NB_HULL & NB_MACHINERY)
  ('TM-NB-HULL', 'T', 'New Building Hull, Welding & NDT Theory',
   'Shipyard quality control, IACS UR Z23, block fabrication, welding qualification, and NDT evaluation',
   'RO Code App. 2 §3.2 / IACS PR 7 §5.4', 'Written exam >= 80% on IACS Rec. 47 & UR Z23', false, 80.00, 0),
  ('PM-NB-HULL', 'P', 'New Building Hull Fabrication & Testing Practical',
   'Supervised shipyard block inspection, NDT review, tank testing, and hull completion witnessed by a Tutor',
   'RO Code App. 2 §3.3 / IACS PR 7 §6', 'Tutor sign-off on >= 2 new-construction hull stages', false, 0.00, 2),
  ('TM-NB-MACH', 'T', 'New Building Machinery Installation & Sea Trials Theory',
   'Machinery installation, piping pressure tests, automation FAT/HAT, and sea trial verification',
   'RO Code App. 2 §3.2 / IACS PR 7 §5.4', 'Written exam >= 80% on commissioning & sea trials', false, 80.00, 0),
  ('PM-NB-MACH', 'P', 'New Building Machinery & Sea Trials Practical',
   'Supervised installation checks, dock trials, and sea trials witnessed by a Tutor',
   'RO Code App. 2 §3.3 / IACS PR 7 §6', 'Tutor sign-off on >= 2 new-construction machinery/trial events', false, 0.00, 2),

  -- ESP & Specialized Ship Types
  ('TM-CLS-ESP', 'T', 'Enhanced Survey Programme (ESP) Theory',
   'IMO ESP Code thickness measurement, close-up surveys, tank pressure testing, and structural evaluation for tankers and bulk carriers',
   'RO Code App. 2 §3.2 / IMO ESP Code', 'Written exam >= 80% on ESP Code & IACS UR Z10', false, 80.00, 0),
  ('PM-CLS-ESP', 'P', 'Enhanced Survey Programme (ESP) Practical',
   'Supervised ESP close-up and thickness measurement surveys on bulk carriers or oil/chemical tankers',
   'RO Code App. 2 §3.3 / IMO ESP Code', 'Tutor sign-off on >= 2 witnessed ESP surveys', false, 0.00, 2),
  ('TM-CLS-GAS-CHEM', 'T', 'Chemical Tanker (IBC/NLS), Gas Carrier (IGC) & IGF Theory',
   'Cargo containment, chemical compatibility, hazardous zone electrical safety, gas detection, and IGF fuel systems',
   'RO Code App. 2 §3.2 / IBC-IGC-IGF', 'Written exam >= 80% on IBC, IGC & IGF Codes', false, 80.00, 0),
  ('PM-CLS-GAS-CHEM', 'P', 'Chemical / Gas Carrier & IGF Practical',
   'Supervised chemical/gas tanker or IGF vessel survey witnessed by a qualified Tutor',
   'RO Code App. 2 §3.3 / IBC-IGC-IGF', 'Tutor sign-off on >= 2 witnessed gas/chemical/IGF surveys', false, 0.00, 2),
  ('TM-CLS-PAX', 'T', 'Passenger Ship & High-Speed Craft (HSC) Theory',
   'SOLAS passenger subdivision, Safe Return to Port, structural fire protection, LSA, and HSC Code requirements',
   'RO Code App. 2 §3.2 / SOLAS & HSC', 'Written exam >= 80% on passenger & HSC safety rules', false, 80.00, 0),
  ('PM-CLS-PAX', 'P', 'Passenger Ship & HSC Practical',
   'Supervised passenger ship or HSC statutory/class survey witnessed by a Tutor',
   'RO Code App. 2 §3.3 / SOLAS & HSC', 'Tutor sign-off on >= 2 witnessed passenger/HSC surveys', false, 0.00, 2),
  ('TM-CLS-MODU-POLAR', 'T', 'MODU, Naval & Polar Code Theory',
   'Offshore drilling units (MODU Code), specialized naval/auxiliary vessels, and Polar Code environmental/structural rules',
   'RO Code App. 2 §3.2 / MODU & Polar', 'Written exam >= 80% on MODU & Polar Code', false, 80.00, 0),
  ('PM-CLS-MODU-POLAR', 'P', 'MODU, Naval & Polar Code Practical',
   'Supervised MODU, specialized craft, or Polar Code survey witnessed by a Tutor',
   'RO Code App. 2 §3.3 / MODU & Polar', 'Tutor sign-off on >= 1 witnessed specialized survey', false, 0.00, 1),

  -- Class Specific Modules (Grid 2)
  ('TM-MOD-BOILER-SHAFT', 'T', 'Boiler & Tailshaft Survey Theory',
   'Main/auxiliary boilers, pressure testing, safety valves, tailshaft withdrawal, and oil-lubricated shaft monitoring',
   'RO Code App. 2 §3.2 / IACS UR Z7', 'Written exam >= 80% on boiler & shaft survey intervals', false, 80.00, 0),
  ('PM-MOD-BOILER-SHAFT', 'P', 'Boiler & Tailshaft Survey Practical',
   'Supervised boiler internal/hydraulic inspection or tailshaft survey witnessed by a Tutor',
   'RO Code App. 2 §3.3', 'Tutor sign-off on >= 1 witnessed boiler/shaft survey', false, 0.00, 1),
  ('TM-MOD-DD-IWS', 'T', 'Dry-Docking (DD) & In-Water Survey (IWS/UWILD) Theory',
   'Outer bottom inspection, sea chests, rudder/propeller clearances, and UWILD diving/ROV inspection procedures',
   'RO Code App. 2 §3.2 / IACS UR Z3', 'Written exam >= 80% on bottom & UWILD criteria', false, 80.00, 0),
  ('PM-MOD-DD-IWS', 'P', 'Dry-Docking & In-Water Survey Practical',
   'Supervised dry-docking bottom survey or UWILD survey witnessed by a Tutor',
   'RO Code App. 2 §3.3 / IACS UR Z3', 'Tutor sign-off on >= 1 witnessed DD or IWS survey', false, 0.00, 1),
  ('TM-MOD-REFCS', 'T', 'Refrigerated Cargo Installation Theory',
   'Marine refrigeration plants, refrigerants, insulated holds, temperature monitoring, and safety devices',
   'RO Code App. 2 §3.2', 'Written exam >= 80% on REFCS rules', false, 80.00, 0),
  ('PM-MOD-REFCS', 'P', 'Refrigerated Cargo Installation Practical',
   'Supervised refrigerated cargo installation periodical survey witnessed by a Tutor',
   'RO Code App. 2 §3.3', 'Tutor sign-off on >= 1 witnessed REFCS survey', false, 0.00, 1),

  -- Statutory Conventions (Grid 3)
  ('TM-STAT-LL-TON', 'T', 'Load Line (ICLL 66/88) & Tonnage (ITC 1969) Theory',
   'Conditions of assignment, freeboard marks, closing appliances, stability booklet, and tonnage measurement verification',
   'RO Code App. 2 §3.2 / ICLL & ITC', 'Written exam >= 80% on Load Line & Tonnage conventions', false, 80.00, 0),
  ('PM-STAT-LL-TON', 'P', 'Load Line & Tonnage Practical',
   'Supervised Load Line or Tonnage statutory survey witnessed by a Tutor',
   'RO Code App. 2 §3.3 / ICLL & ITC', 'Tutor sign-off on >= 1 witnessed LL/TON survey', false, 0.00, 1),
  ('TM-STAT-SOLAS', 'T', 'SOLAS Statutory Survey Theory (SC/SE/SR/DG/IMSBC)',
   'SOLAS Safety Construction, Safety Equipment, Safety Radio, Dangerous Goods, and IMSBC statutory survey theory',
   'RO Code App. 2 §3.2 / SOLAS & HSSC', 'Written exam >= 80% across SOLAS Ch. II-1, II-2, III, IV, V', false, 80.00, 0),
  ('PM-STAT-SOLAS', 'P', 'SOLAS Statutory Survey Practical',
   'Supervised statutory SOLAS (SC/SE/SR/DG/IMSBC) surveys witnessed by a Tutor',
   'RO Code App. 2 §3.3 / SOLAS & HSSC', 'Tutor sign-off on >= 2 witnessed SOLAS surveys', false, 0.00, 2),
  ('TM-STAT-MARPOL', 'T', 'MARPOL & Environmental Statutory Theory',
   'MARPOL Annex I-VI (IOPP/ISPP/IAPP), BWM Convention, and AFS Convention statutory survey theory',
   'RO Code App. 2 §3.2 / MARPOL-BWM-AFS', 'Written exam >= 80% on MARPOL, BWM & AFS verification', false, 80.00, 0),
  ('PM-STAT-MARPOL', 'P', 'MARPOL & Environmental Practical',
   'Supervised statutory MARPOL (IOPP/ISPP/IAPP), BWM, or AFS surveys witnessed by a Tutor',
   'RO Code App. 2 §3.3 / MARPOL-BWM-AFS', 'Tutor sign-off on >= 1 witnessed MARPOL/BWM/AFS survey', false, 0.00, 1)
on conflict (code) do update set
  module_type = excluded.module_type,
  title = excluded.title,
  description = excluded.description,
  ro_code_ref = excluded.ro_code_ref,
  evaluation_criteria = excluded.evaluation_criteria,
  is_general = excluded.is_general,
  min_exam_score = excluded.min_exam_score,
  min_practical_count = excluded.min_practical_count;

-- Module-to-Course Links
insert into qual.module_course_map (module_code, course_code, is_mandatory) values
  ('TM-GEN-RO',           'TRN-RO-CORE',       true),
  ('TM-CLS-HULL',         'TRN-RO-CORE',       true),
  ('TM-CLS-MACH',         'TRN-CLS-MACH',      true),
  ('TM-NB-HULL',          'TRN-NB-HULL',       true),
  ('TM-NB-MACH',          'TRN-NB-MACH',       true),
  ('TM-CLS-ESP',          'TRN-ESP-THEORY',    true),
  ('TM-CLS-GAS-CHEM',     'TRN-IGC-IGF',       true),
  ('TM-CLS-PAX',          'TRN-PASS-HSC',      true),
  ('TM-CLS-MODU-POLAR',   'TRN-MODU-POLAR',    true),
  ('TM-MOD-BOILER-SHAFT', 'TRN-CLS-MACH',      true),
  ('TM-MOD-DD-IWS',       'TRN-RO-CORE',       true),
  ('TM-MOD-REFCS',        'TRN-CLS-MACH',      true),
  ('TM-STAT-LL-TON',      'TRN-LL-TON',        true),
  ('TM-STAT-SOLAS',       'TRN-SOLAS-THEORY',  true),
  ('TM-STAT-MARPOL',      'TRN-MARPOL-THEORY', true)
on conflict (module_code, course_code) do update set
  is_mandatory = excluded.is_mandatory;

-- RO Code Appendix 2 & IACS PR 7 Prerequisite DAG (strict ordering: General -> Core T -> Specialized T -> Practical P)
insert into qual.training_module_dependency (module_code, prerequisite_module_code, dependency_kind) values
  -- Core discipline T modules depend on General RO Code foundation
  ('TM-CLS-HULL',         'TM-GEN-RO',           'strict'),
  ('TM-CLS-MACH',         'TM-GEN-RO',           'strict'),
  ('TM-STAT-LL-TON',      'TM-GEN-RO',           'strict'),
  ('TM-STAT-SOLAS',       'TM-GEN-RO',           'strict'),
  ('TM-STAT-MARPOL',      'TM-GEN-RO',           'strict'),

  -- Specialized / New-Building / Class-Module T modules depend on Core T modules
  ('TM-NB-HULL',          'TM-CLS-HULL',         'strict'),
  ('TM-NB-MACH',          'TM-CLS-MACH',         'strict'),
  ('TM-CLS-ESP',          'TM-CLS-HULL',         'strict'),
  ('TM-CLS-GAS-CHEM',     'TM-CLS-ESP',          'strict'),
  ('TM-CLS-PAX',          'TM-CLS-HULL',         'strict'),
  ('TM-CLS-PAX',          'TM-STAT-SOLAS',       'strict'),
  ('TM-CLS-MODU-POLAR',   'TM-CLS-HULL',         'strict'),
  ('TM-MOD-BOILER-SHAFT', 'TM-CLS-MACH',         'strict'),
  ('TM-MOD-DD-IWS',       'TM-CLS-HULL',         'strict'),
  ('TM-MOD-REFCS',        'TM-CLS-MACH',         'strict'),

  -- Practical P modules strictly require their paired Theoretical T module
  ('PM-CLS-HULL',         'TM-CLS-HULL',         'strict'),
  ('PM-CLS-MACH',         'TM-CLS-MACH',         'strict'),
  ('PM-NB-HULL',          'TM-NB-HULL',          'strict'),
  ('PM-NB-MACH',          'TM-NB-MACH',          'strict'),
  ('PM-CLS-ESP',          'TM-CLS-ESP',          'strict'),
  ('PM-CLS-GAS-CHEM',     'TM-CLS-GAS-CHEM',     'strict'),
  ('PM-CLS-PAX',          'TM-CLS-PAX',          'strict'),
  ('PM-CLS-MODU-POLAR',   'TM-CLS-MODU-POLAR',   'strict'),
  ('PM-MOD-BOILER-SHAFT', 'TM-MOD-BOILER-SHAFT', 'strict'),
  ('PM-MOD-DD-IWS',       'TM-MOD-DD-IWS',       'strict'),
  ('PM-MOD-REFCS',        'TM-MOD-REFCS',        'strict'),
  ('PM-STAT-LL-TON',      'TM-STAT-LL-TON',      'strict'),
  ('PM-STAT-SOLAS',       'TM-STAT-SOLAS',       'strict'),
  ('PM-STAT-MARPOL',      'TM-STAT-MARPOL',      'strict')
on conflict (module_code, prerequisite_module_code) do update set
  dependency_kind = excluded.dependency_kind;

-- Complete Mapping of all 32 Qualification Matrix Rows (including column-specific NB_HULL / NB_MACHINERY rules)
insert into qual.matrix_row_module_map (row_code, col_code, module_code, min_target_level)
select v.row_code, v.col_code, v.module_code, 'Q'
  from (values
    -- Grid 1: Class (9 vessel groups) — In-Service & General
    ('GEN',   '*',            'TM-CLS-HULL'),       ('GEN',   '*',            'PM-CLS-HULL'),
    ('GEN',   '*',            'TM-CLS-MACH'),       ('GEN',   '*',            'PM-CLS-MACH'),
    ('GEN',   'NB_HULL',      'TM-NB-HULL'),        ('GEN',   'NB_HULL',      'PM-NB-HULL'),
    ('GEN',   'NB_MACHINERY', 'TM-NB-MACH'),        ('GEN',   'NB_MACHINERY', 'PM-NB-MACH'),

    ('OTHER', '*',            'TM-CLS-HULL'),       ('OTHER', '*',            'PM-CLS-HULL'),
    ('OTHER', '*',            'TM-CLS-MACH'),       ('OTHER', '*',            'PM-CLS-MACH'),
    ('OTHER', 'NB_HULL',      'TM-NB-HULL'),        ('OTHER', 'NB_HULL',      'PM-NB-HULL'),
    ('OTHER', 'NB_MACHINERY', 'TM-NB-MACH'),        ('OTHER', 'NB_MACHINERY', 'PM-NB-MACH'),

    ('BULK',  '*',            'TM-CLS-ESP'),        ('BULK',  '*',            'PM-CLS-ESP'),
    ('BULK',  'NB_HULL',      'TM-NB-HULL'),        ('BULK',  'NB_HULL',      'PM-NB-HULL'),
    ('BULK',  'NB_MACHINERY', 'TM-NB-MACH'),        ('BULK',  'NB_MACHINERY', 'PM-NB-MACH'),

    ('OIL',   '*',            'TM-CLS-ESP'),        ('OIL',   '*',            'PM-CLS-ESP'),
    ('OIL',   'NB_HULL',      'TM-NB-HULL'),        ('OIL',   'NB_HULL',      'PM-NB-HULL'),
    ('OIL',   'NB_MACHINERY', 'TM-NB-MACH'),        ('OIL',   'NB_MACHINERY', 'PM-NB-MACH'),

    ('CHE',   '*',            'TM-CLS-GAS-CHEM'),   ('CHE',   '*',            'PM-CLS-GAS-CHEM'),
    ('CHE',   'NB_HULL',      'TM-NB-HULL'),        ('CHE',   'NB_HULL',      'PM-NB-HULL'),
    ('CHE',   'NB_MACHINERY', 'TM-NB-MACH'),        ('CHE',   'NB_MACHINERY', 'PM-NB-MACH'),

    ('PAX',   '*',            'TM-CLS-PAX'),        ('PAX',   '*',            'PM-CLS-PAX'),
    ('PAX',   'NB_HULL',      'TM-NB-HULL'),        ('PAX',   'NB_HULL',      'PM-NB-HULL'),
    ('PAX',   'NB_MACHINERY', 'TM-NB-MACH'),        ('PAX',   'NB_MACHINERY', 'PM-NB-MACH'),

    ('MODU',  '*',            'TM-CLS-MODU-POLAR'), ('MODU',  '*',            'PM-CLS-MODU-POLAR'),
    ('HSC',   '*',            'TM-CLS-PAX'),        ('HSC',   '*',            'PM-CLS-PAX'),
    ('MIL',   '*',            'TM-CLS-MODU-POLAR'), ('MIL',   '*',            'PM-CLS-MODU-POLAR'),

    -- Grid 2: Class Specific Modules (5 rows)
    ('BOILER', '*',           'TM-MOD-BOILER-SHAFT'), ('BOILER', '*',         'PM-MOD-BOILER-SHAFT'),
    ('SHAFT',  '*',           'TM-MOD-BOILER-SHAFT'), ('SHAFT',  '*',         'PM-MOD-BOILER-SHAFT'),
    ('DD',     '*',           'TM-MOD-DD-IWS'),       ('DD',     '*',         'PM-MOD-DD-IWS'),
    ('IWS',    '*',           'TM-MOD-DD-IWS'),       ('IWS',    '*',         'PM-MOD-DD-IWS'),
    ('REFCS',  '*',           'TM-MOD-REFCS'),        ('REFCS',  '*',         'PM-MOD-REFCS'),

    -- Grid 3: Statutory Conventions (18 rows)
    ('TON',         '*',      'TM-STAT-LL-TON'),    ('TON',         '*',      'PM-STAT-LL-TON'),
    ('LL',          '*',      'TM-STAT-LL-TON'),    ('LL',          '*',      'PM-STAT-LL-TON'),
    ('PSS',         '*',      'TM-CLS-PAX'),        ('PSS',         '*',      'PM-CLS-PAX'),
    ('SC',          '*',      'TM-STAT-SOLAS'),     ('SC',          '*',      'PM-STAT-SOLAS'),
    ('SE',          '*',      'TM-STAT-SOLAS'),     ('SE',          '*',      'PM-STAT-SOLAS'),
    ('SR',          '*',      'TM-STAT-SOLAS'),     ('SR',          '*',      'PM-STAT-SOLAS'),
    ('DG',          '*',      'TM-STAT-SOLAS'),     ('DG',          '*',      'PM-STAT-SOLAS'),
    ('IMSBC',       '*',      'TM-STAT-SOLAS'),     ('IMSBC',       '*',      'PM-STAT-SOLAS'),
    ('IOPP',        '*',      'TM-STAT-MARPOL'),    ('IOPP',        '*',      'PM-STAT-MARPOL'),
    ('IOPP_TANKER', '*',      'TM-STAT-MARPOL'),    ('IOPP_TANKER', '*',      'PM-STAT-MARPOL'),
    ('IOPP_TANKER', '*',      'TM-CLS-ESP'),        ('IOPP_TANKER', '*',      'PM-CLS-ESP'),
    ('NLS',         '*',      'TM-CLS-GAS-CHEM'),   ('NLS',         '*',      'PM-CLS-GAS-CHEM'),
    ('ISPP',        '*',      'TM-STAT-MARPOL'),    ('ISPP',        '*',      'PM-STAT-MARPOL'),
    ('IAPP',        '*',      'TM-STAT-MARPOL'),    ('IAPP',        '*',      'PM-STAT-MARPOL'),
    ('AFS',         '*',      'TM-STAT-MARPOL'),    ('AFS',         '*',      'PM-STAT-MARPOL'),
    ('BWM',         '*',      'TM-STAT-MARPOL'),    ('BWM',         '*',      'PM-STAT-MARPOL'),
    ('IGC',         '*',      'TM-CLS-GAS-CHEM'),   ('IGC',         '*',      'PM-CLS-GAS-CHEM'),
    ('IGF',         '*',      'TM-CLS-GAS-CHEM'),   ('IGF',         '*',      'PM-CLS-GAS-CHEM'),
    ('POLAR',       '*',      'TM-CLS-MODU-POLAR'), ('POLAR',       '*',      'PM-CLS-MODU-POLAR')
  ) as v(row_code, col_code, module_code)
  join qual.matrix_row r on r.code = v.row_code
  join qual.training_module m on m.code = v.module_code
on conflict (row_code, col_code, module_code) do nothing;

-- IACS PR 7 §10: Set 24-month survey inactivity limit on ESP & high-risk statutory scopes
update qual.matrix_row
   set inactivity_limit_months = 24
 where code in ('BULK', 'OIL', 'CHE', 'PAX', 'MODU', 'HSC', 'PSS', 'IOPP_TANKER', 'NLS', 'IGC', 'IGF', 'POLAR')
   and inactivity_limit_months is null;
