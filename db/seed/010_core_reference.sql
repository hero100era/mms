-- Reference data for the organisation model.

insert into core.region (code, name) values
  ('CN-EAST', 'East China'),
  ('CN-SOUTH', 'South China')
on conflict (code) do update set name = excluded.name;

insert into core.org_unit_type (code, scoping, default_family) values
  ('head_office', 'global', null),
  ('ho_department', 'global', null),
  ('regional_office', 'location', null),
  ('station', 'location', null),
  ('plan_approval_centre', 'routed', 'plan'),
  ('mts_centre', 'location', 'mts')
on conflict (code) do update
  set scoping = excluded.scoping, default_family = excluded.default_family;

insert into audit_trail.retention_class
  (class_code, name, description, statutory_retention_years, active_db_retention_years, disposition_policy, requires_worm, crypto_shred_eligible)
values
  ('RC-1', 'Identity and Access', 'Authentication attempts, session histories, role assignment changes, user status transitions', 7, 2, 'cold_archive', true, true),
  ('RC-2', 'Operational Surveys & Triage', 'Operational survey triage, attendances, non-conformities, Conditions of Class (CoC), deficiencies', 10, 5, 'cold_archive', true, false),
  ('RC-3', 'Technical Ship Data & Plan Approvals', 'Ship particulars, hull/machinery specifications, approved drawings, technical stability calculations', 30, 10, 'cold_immutable', true, false),
  ('RC-4', 'Issued Statutory & Class Certificates', 'Formal interim/full-term class and statutory certificates, statements of compliance, certified reports', 30, 10, 'cold_immutable', true, false),
  ('RC-5', 'Row-Level Audit Change Log', 'Granular row modification diffs captured by private.audit_capture() on all domain tables', 30, 2, 'seal_and_worm', true, true),
  ('RC-6', 'Administrative Events', 'Structural organizational changes: unit creation/closure, MTS coverage, routing rule changes, user account suspension', 7, 3, 'cold_archive', true, false),
  ('RC-7', 'Database Schema Changes & Migration Ledgers', 'Migration ledger (public.schema_migrations), Git history, pgaudit DDL logs', null, null, 'perpetual', true, false)
on conflict (class_code) do update
  set name = excluded.name,
      description = excluded.description,
      statutory_retention_years = excluded.statutory_retention_years,
      active_db_retention_years = excluded.active_db_retention_years,
      disposition_policy = excluded.disposition_policy,
      requires_worm = excluded.requires_worm,
      crypto_shred_eligible = excluded.crypto_shred_eligible;

insert into audit_trail.table_retention_policy (schema_name, table_name, retention_class, description) values
  ('iam', 'app_user', 'RC-1', 'Identity and access user profiles'),
  ('iam', 'session', 'RC-1', 'User sessions and login activity'),
  ('iam', 'role_assignment', 'RC-1', 'Capability role assignments'),
  ('iam', 'staff_position', 'RC-1', 'Staff position assignments and compensation grades'),
  ('survey', 'survey_request', 'RC-2', 'Operational survey triage and requests'),
  ('fleet', 'ship', 'RC-3', 'Vessel particulars and technical registers'),
  ('core', 'document', 'RC-4', 'Issued artifacts and documentation metadata'),
  ('core', 'document_version', 'RC-4', 'Document binary hashes and versions'),
  ('audit_trail', 'malware_scan_run', 'RC-1', 'Malware scanning execution run records and threat detection ledger'),
  ('core', 'org_unit', 'RC-6', 'Organizational structure and units'),
  ('party', 'organization', 'RC-6', 'Customer and partner organizations'),
  ('qual', 'qualification', 'RC-6', 'Qualification catalog'),
  ('qual', 'matrix_row', 'RC-6', 'Surveyor qualification matrix row catalog'),
  ('qual', 'matrix_column', 'RC-6', 'Surveyor qualification matrix column catalog'),
  ('qual', 'matrix_cell_rule', 'RC-6', 'Surveyor qualification matrix cell applicability rules'),
  ('qual', 'staff_matrix_entry', 'RC-1', 'Per-surveyor qualification matrix authorizations'),
  ('qual', 'staff_competency_profile', 'RC-1', 'RO Code entry qualification, exclusivity, and trainer/tutor/monitor designations'),
  ('qual', 'training_module', 'RC-6', 'RO Code Appendix 2 theoretical and practical training modules'),
  ('qual', 'training_plan', 'RC-1', 'Surveyor onboarding and scope-expansion training plans'),
  ('qual', 'training_plan_target', 'RC-1', 'Intended qualification targets inside surveyor training plans'),
  ('qual', 'staff_module_enrollment', 'RC-1', 'Surveyor T-module examinations and P-module tutor confirmations'),
  ('qual', 'staff_course_enrollment', 'RC-1', 'Mandatory training, refresher, and remedial course enrollments'),
  ('qual', 'remedial_case', 'RC-1', 'HO Training and Compliance corrective suspension and remedial cases'),
  ('qual', 'remedial_requirement', 'RC-1', 'Mandatory remedial conditions required prior to qualification reinstatement'),
  ('qual', 'annual_performance_review', 'RC-1', 'Annual performance review verifying qualification maintenance and activity monitoring (RO Code App. 1 A1.8.3 / A1.9.5)'),
  ('iam', 'position_proposal', 'RC-1', 'Directory-derived staff position proposals'),
  ('iam', 'org_membership', 'RC-1', 'External organization user memberships'),
  ('iam', 'user_contact', 'RC-1', 'External user personal contact details'),
  ('party', 'organization_address', 'RC-6', 'Organization registered, operational, and billing addresses'),
  ('core', 'org_unit_coverage', 'RC-6', 'Temporary organizational unit coverage delegations'),
  ('core', 'routing_rule', 'RC-6', 'Work-type and regional routing rules'),
  ('fleet', 'ship_party', 'RC-3', 'Vessel company and party role associations'),
  ('survey', 'job', 'RC-2', 'Statutory survey and audit jobs')
on conflict (schema_name, table_name) do update
  set retention_class = excluded.retention_class,
      description = excluded.description;

insert into audit_trail.event_type (code, description, regulated, reason_required, retention_class) values
  ('org.unit.created', 'Organisation unit created', true, true, 'RC-6'),
  ('org.unit.changed', 'Organisation unit changed', true, true, 'RC-6'),
  ('org.unit.closed', 'Organisation unit closed', true, true, 'RC-6'),
  ('org.coverage.granted', 'Coverage granted', true, true, 'RC-6'),
  ('org.coverage.ended', 'Coverage ended', true, true, 'RC-6'),
  ('org.routing_rule.changed', 'Routing rule changed', true, true, 'RC-6'),

  ('auth.login.success', 'Login succeeded', true, false, 'RC-1'),
  ('auth.login.failure', 'Login failed', true, false, 'RC-1'),
  ('auth.logout', 'Logout', true, false, 'RC-1'),
  ('auth.session.created', 'Session created', true, false, 'RC-1'),
  ('auth.session.revoked', 'Session revoked', true, false, 'RC-1'),
  ('auth.role.switched', 'Role switched', true, false, 'RC-1'),
  ('auth.role_assignment.granted', 'Role assignment granted', true, true, 'RC-1'),
  ('auth.role_assignment.revoked', 'Role assignment revoked', true, true, 'RC-1'),
  ('auth.identity.linked', 'Identity linked', true, false, 'RC-1'),
  ('auth.identity.unlinked', 'Identity unlinked', true, false, 'RC-1'),
  ('auth.password.set', 'Password set', true, false, 'RC-1'),
  ('auth.password.changed', 'Password changed', true, false, 'RC-1'),
  ('auth.password.reset_requested', 'Password reset requested', true, false, 'RC-1'),
  ('auth.password.reset_completed', 'Password reset completed', true, false, 'RC-1'),
  ('auth.invite.created', 'Invite created', true, false, 'RC-1'),
  ('auth.invite.accepted', 'Invite accepted', true, false, 'RC-1'),
  ('auth.invite.expired', 'Invite expired', true, false, 'RC-1'),
  ('auth.membership.granted', 'Membership granted', true, true, 'RC-1'),
  ('auth.membership.updated', 'Organization membership or contact updated', true, true, 'RC-1'),
  ('auth.membership.revoked', 'Membership revoked', true, true, 'RC-1'),
  ('auth.org_admin.transferred', 'Organization admin transferred', true, true, 'RC-1'),
  ('auth.user.created', 'User created', true, true, 'RC-1'),
  ('auth.user_contact.updated', 'External user personal contact updated', true, false, 'RC-1'),
  ('party.organization.updated', 'Organization profile updated', true, true, 'RC-6'),
  ('party.organization_address.upserted', 'Organization address added or updated', true, true, 'RC-6'),
  ('party.organization_address.removed', 'Organization address closed', true, true, 'RC-6'),
  ('auth.user.suspended', 'User suspended', true, true, 'RC-1'),
  ('auth.user.reactivated', 'User reactivated', true, true, 'RC-1'),
  ('auth.user.deactivated', 'User deactivated', true, true, 'RC-1'),
  ('auth.lockout', 'Account lockout', true, false, 'RC-1'),
  ('auth.stepup.success', 'Step-up succeeded', true, false, 'RC-1'),
  ('auth.stepup.failure', 'Step-up failed', true, false, 'RC-1'),
  ('auth.mfa.enrolled', 'MFA enrolled', true, false, 'RC-1'),
  ('auth.mfa.disabled', 'MFA disabled', true, false, 'RC-1'),
  ('auth.breakglass.activated', 'Break-glass activated', true, true, 'RC-1'),
  ('auth.breakglass.deactivated', 'Break-glass deactivated', true, true, 'RC-1'),
  ('auth.breakglass.denied', 'Denied: break-glass disabled', true, false, 'RC-1'),
  ('auth.breakglass.failure', 'Break-glass activation failed', true, false, 'RC-1'),
  ('auth.breakglass.registered', 'Break-glass account registered', true, true, 'RC-1'),
  ('auth.breakglass.drill_recorded', 'Break-glass drill recorded with evidence', true, false, 'RC-1'),
  ('auth.mfa.success', 'MFA challenge succeeded', true, false, 'RC-1'),
  ('auth.mfa.failure', 'MFA challenge failed', true, false, 'RC-1'),
  ('authz.denied.out_of_scope', 'Denied: out of scope', true, false, 'RC-1'),
  ('authz.denied.insufficient_authority', 'Denied: insufficient authority', true, false, 'RC-1'),
  ('authz.denied.break_glass_forbidden', 'Denied: break-glass forbidden operation', true, false, 'RC-1'),
  ('iam.position.changed', 'Position changed', true, true, 'RC-1'),
  ('iam.position.closed', 'Position closed', true, true, 'RC-1'),
  ('iam.assignment.granted', 'Role assignment granted', true, true, 'RC-1'),
  ('iam.assignment.revoked', 'Role assignment revoked', true, true, 'RC-1'),
  ('iam.position.proposed', 'Position proposed from directory attributes', true, false, 'RC-1'),
  ('iam.position.proposal_confirmed', 'Position proposal confirmed', true, true, 'RC-1'),
  ('iam.position.proposal_rejected', 'Position proposal rejected', true, true, 'RC-1'),
  ('survey.request.created', 'Survey request created', true, false, 'RC-2'),
  ('survey.request.submitted', 'Survey request submitted', true, false, 'RC-2'),
  ('survey.request.accepted', 'Survey request accepted', true, true, 'RC-2'),
  ('survey.request.clarification_requested', 'Survey request clarification requested', true, true, 'RC-2'),
  ('survey.request.rejected', 'Survey request rejected', true, true, 'RC-2'),
  ('survey.request.transferred', 'Survey request transferred', true, true, 'RC-2'),
  ('survey.request.updated', 'Survey request updated', true, true, 'RC-2'),
  ('survey.request.recalled', 'Survey request recalled to draft', true, true, 'RC-2'),
  ('survey.request.cancelled', 'Survey request cancelled', true, true, 'RC-2'),
  ('survey.job.created', 'Survey or operational job created', true, false, 'RC-2'),
  ('survey.job.assigned', 'Survey job lead and reviewer assigned', true, true, 'RC-2'),
  ('survey.job.lead_reassigned', 'Survey job lead reassigned', true, true, 'RC-2'),
  ('survey.job.reviewer_reassigned', 'Survey job reviewer reassigned', true, true, 'RC-2'),
  ('survey.job.submitted_for_review', 'Survey job submitted for technical review', true, true, 'RC-2'),
  ('survey.job.review_approved', 'Survey job technical review approved', true, true, 'RC-2'),
  ('survey.job.revision_requested', 'Survey job revision requested by reviewer', true, true, 'RC-2'),
  ('survey.job.completed', 'Survey job completed', true, true, 'RC-2'),
  ('survey.job.cancelled', 'Survey job cancelled', true, true, 'RC-2'),
  ('survey.attendance.recorded', 'Field attendance session recorded', true, false, 'RC-2'),
  ('survey.billing_milestone.created', 'Job billing milestone recorded', true, false, 'RC-2'),
  ('fleet.finding.created', 'Finding or condition of class issued', true, true, 'RC-2'),
  ('fleet.finding.updated', 'Finding or condition of class updated', true, true, 'RC-2'),
  ('fleet.finding.postponed', 'Finding or condition of class postponed', true, true, 'RC-2'),
  ('fleet.finding.closed', 'Finding or condition of class closed', true, true, 'RC-2'),
  ('fleet.finding.deleted', 'Finding or condition of class voided/deleted', true, true, 'RC-2'),
  ('core.document.created', 'Document version attached', true, false, 'RC-4'),
  ('core.document.scan_passed', 'Malware scan passed clean for document version', true, false, 'RC-4'),
  ('core.document.malware_detected', 'Malware threat detected in uploaded document', true, false, 'RC-1'),
  ('core.document.scan_claim_released', 'Scan claim released before a verdict was recorded', true, false, 'RC-4'),
  ('privacy.crypto_shred.executed', 'Personal data encryption key destroyed for data subject', true, true, 'RC-1'),
  ('audit_trail.retention.purged', 'Expired audit records purged from active DB following WORM sealing', true, true, 'RC-6'),
  ('audit_trail.retention.hold_applied', 'Retention hold applied to records', true, true, 'RC-6'),
  ('qual.qualification.granted', 'Staff qualification granted', true, true, 'RC-1'),
  ('qual.qualification.suspended', 'Staff qualification suspended', true, true, 'RC-1'),
  ('qual.qualification.reinstated', 'Staff qualification reinstated', true, true, 'RC-1'),
  ('qual.qualification.revoked', 'Staff qualification revoked', true, true, 'RC-1'),
  ('qual.training_course.upserted', 'Theoretical or refresher training course created or updated', true, false, 'RC-1'),
  ('qual.training_course.deleted', 'Unreferenced training course deleted from catalog', true, false, 'RC-1'),
  ('qual.training_course.deactivated', 'Referenced training course deactivated and unlinked from modules', true, false, 'RC-1'),
  ('qual.training_record.submitted', 'Staff theoretical training record submitted', true, false, 'RC-1'),
  ('qual.training_record.verified', 'Staff theoretical training record verified', true, true, 'RC-1'),
  ('qual.training_record.rejected', 'Staff theoretical training record rejected', true, true, 'RC-1'),
  ('qual.practical.logged', 'Supervised practical training activity logged', true, false, 'RC-1'),
  ('qual.practical.signed_off', 'Supervised practical training signed off by mentor', true, true, 'RC-1'),
  ('qual.monitoring.recorded', 'Witnessed activity monitoring record submitted', true, true, 'RC-1'),
  ('qual.flag.granted', 'Flag administration authorization granted', true, true, 'RC-1'),
  ('qual.flag.suspended', 'Flag administration authorization suspended', true, true, 'RC-1'),
  ('qual.flag.reinstated', 'Flag administration authorization reinstated', true, true, 'RC-1'),
  ('qual.flag.revoked', 'Flag administration authorization revoked', true, true, 'RC-1'),
  ('qual.expiry_reminder.enqueued', 'Qualification and monitoring expiry reminder enqueued', true, false, 'RC-1'),
  ('qual.matrix_row.upserted', 'Qualification matrix row created or updated', true, true, 'RC-6'),
  ('qual.matrix.updated', 'Staff qualification matrix authorizations updated', true, true, 'RC-1'),
  ('qual.profile.updated', 'Surveyor competency profile and exclusivity/designations updated', true, true, 'RC-1'),
  ('qual.module.upserted', 'RO Code training module created or updated', true, true, 'RC-6'),
  ('qual.training_plan.created', 'Surveyor onboarding or expansion training plan created and enrolled', true, true, 'RC-1'),
  ('qual.module.examined', 'Theoretical training module examined by authorized trainer', true, true, 'RC-1'),
  ('qual.module.tutor_confirmed', 'Practical training module confirmed by qualified tutor', true, true, 'RC-1'),
  ('qual.module.prior_experience_credited', 'Training module credited via prior RO experience (IACS PR 7 §5.5)', true, true, 'RC-1'),
  ('qual.plan.approved', 'Onboarding/upgrade training plan approved under four-eyes principle', true, true, 'RC-1'),
  ('qual.plan.rejected', 'Onboarding/upgrade training plan rejected by reviewer', true, true, 'RC-1'),
  ('qual.module.prior_experience_requested', 'Prior RO experience credit requested for training module (PR 7 §5.5)', true, true, 'RC-1'),
  ('qual.target.recommended', 'Qualification matrix target recommended for independent approval', true, true, 'RC-1'),
  ('qual.monitoring.reviewed', 'Activity monitoring report reviewed and signed off under four-eyes', true, true, 'RC-1'),
  ('qual.remedial.reinstatement_proposed', 'Remedial case reinstatement proposed for independent approval', true, true, 'RC-1'),
  ('qual.module.dependency_changed', 'RO Code Appendix 2 module prerequisite dependency updated', true, true, 'RC-6'),
  ('qual.module.mapping_changed', 'Matrix row/column to training module mapping updated', true, true, 'RC-6'),
  ('qual.training_plan.target_granted', 'Qualification matrix target granted upon completion of T and P modules', true, true, 'RC-1'),
  ('qual.course.batch_enrolled', 'Mandatory refresher or regulatory update course batch-enrolled', true, true, 'RC-1'),
  ('qual.remedial.opened', 'Corrective action case opened and affected qualifications suspended', true, true, 'RC-1'),
  ('qual.remedial.requirement_completed', 'Remedial condition verified completed', true, true, 'RC-1'),
  ('qual.remedial.reinstated', 'Corrective suspension lifted and probationary monitoring scheduled', true, true, 'RC-1'),
  ('qual.compliance.auto_suspended', 'Qualification automatically suspended after monitoring or refresher grace period elapsed', true, true, 'RC-1'),
  ('qual.plan.module_added', 'Additional training module documented and added to training plan (RO Code App. 1 A1.4.5)', true, true, 'RC-1'),
  ('qual.annual_review.recorded', 'Annual performance review verifying qualification maintenance recorded (RO Code App. 1 A1.8.3 / A1.9.5)', true, true, 'RC-1'),
  ('survey.job.participant_set', 'Survey job trainee or monitor participant updated', true, false, 'RC-2'),
  ('core.upload.failed', 'Upload failed or was abandoned before becoming a document', true, false, 'RC-4'),
  ('core.document.promoted', 'Quarantined clean document version promoted to permanent storage', true, false, 'RC-4'),
  ('fleet.ship.status_changed', 'Vessel service status changed', true, true, 'RC-3'),
  ('fleet.ship.registered', 'Vessel registered in fleet database', true, false, 'RC-3'),
  ('fleet.ship.newbuilding_registered', 'Newbuilding vessel registered prior to IMO/flag assignment', true, false, 'RC-3'),
  ('fleet.ship.imo_assigned', 'IMO number permanently assigned to vessel', true, true, 'RC-3'),
  ('fleet.ship.imo_exemption_set', 'IMO scheme exemption recorded for non-IMO vessel', true, true, 'RC-3'),
  ('fleet.ship.responsible_office_changed', 'Vessel responsible office updated', true, false, 'RC-3'),
  ('fleet.ship.classification_society_changed', 'Vessel classification society updated', true, false, 'RC-3'),
  ('party.organization.created', 'Company registered in party directory', true, false, 'RC-6'),
  ('party.organization.responsible_office_changed', 'Company responsible office updated', true, false, 'RC-6'),
  ('fleet.certificate.created', 'Vessel certificate recorded', true, false, 'RC-3'),
  ('fleet.survey_audit.created', 'Vessel survey or audit schedule recorded', true, false, 'RC-3'),
  ('fleet.survey_audit.extended', 'Vessel survey or audit extended or postponed', true, true, 'RC-3'),
  ('fleet.ship_notation.requested', 'Ship class notation requested', true, false, 'RC-3'),
  ('fleet.ship_notation.assigned', 'Ship class notation assigned (activated)', true, false, 'RC-3'),
  ('fleet.ship_notation.suspended', 'Ship class notation suspended', true, true, 'RC-3'),
  ('fleet.ship_notation.reinstated', 'Ship class notation reinstated', true, true, 'RC-3'),
  ('fleet.ship_notation.withdrawn', 'Ship class notation withdrawn', true, true, 'RC-3'),
  ('fleet.ship_notation.cancelled', 'Ship class notation request cancelled', true, false, 'RC-3'),
  ('fleet.ship_notation.amended', 'Ship class notation parameters amended', true, true, 'RC-3'),
  ('fleet.ship_notation.converted', 'Ship class notation superseded/converted', true, true, 'RC-3'),
  ('core.breakdown_template.created', 'Breakdown template draft created', true, false, 'RC-3'),
  ('core.breakdown_template.updated', 'Breakdown template draft updated', true, false, 'RC-3'),
  ('core.breakdown_template.deleted', 'Breakdown template draft deleted', true, false, 'RC-3'),
  ('core.breakdown_template.published', 'Breakdown template published', true, false, 'RC-3'),
  ('core.breakdown_template.retired', 'Breakdown template retired', true, true, 'RC-3'),
  ('fleet.ship.breakdown.instantiated', 'Ship breakdown instantiated from template', true, false, 'RC-3'),
  ('fleet.ship.breakdown.cloned', 'Ship breakdown cloned from sister vessel', true, false, 'RC-3'),
  ('fleet.ship.breakdown.node_added', 'Ship breakdown node added', true, false, 'RC-3'),
  ('fleet.ship.breakdown.node_updated', 'Ship breakdown node updated', true, false, 'RC-3'),
  ('fleet.ship.breakdown.node_moved', 'Ship breakdown node moved', true, false, 'RC-3'),
  ('fleet.ship.breakdown.particulars_updated', 'Ship breakdown node particulars updated', true, false, 'RC-3'),
  ('fleet.ship.breakdown.node_removed', 'Ship breakdown node removed', true, true, 'RC-3'),
  ('fleet.ship.breakdown.node_replaced', 'Ship breakdown node replaced', true, true, 'RC-3'),
  ('fleet.ship.breakdown.template_upgraded', 'Ship breakdown template upgraded', true, false, 'RC-3'),
  ('fleet.ship.breakdown.condition_recorded', 'Ship breakdown ESP condition recorded', true, false, 'RC-3'),
  ('core.class_notation.saved', 'Class notation catalogue entry created or updated', true, false, 'RC-6'),
  ('core.class_notation.deleted', 'Unreferenced class notation catalogue entry deleted', true, false, 'RC-6'),
  ('core.notation_group_rendering.deleted', 'Notation group rendering rule deleted', true, false, 'RC-6')
on conflict (code) do update
  set description = excluded.description,
      regulated = excluded.regulated,
      reason_required = excluded.reason_required,
      retention_class = excluded.retention_class;

-- ADR-0023 §8: only these engines may settle a scan verdict. The mock exists so
-- tests and local development never need a daemon, and is explicitly marked
-- non-production so the production path refuses it rather than trusting the name.
insert into private.approved_scanner_engine (engine, description, production) values
  ('clamav', 'ClamAV via clamd stream protocol', true),
  ('defender', 'Microsoft Defender for Storage (blob index tags)', true),
  ('mock', 'Deterministic test double; never scans real bytes', false)
on conflict (engine) do update
  set description = excluded.description;


-- ---------------------------------------------------------------------------
-- Maritime classification and survey reference data
-- ---------------------------------------------------------------------------

insert into core.administration_type (code, name) values
  ('C', 'Civilian'),
  ('N', 'Naval'),
  ('O', 'Other'),
  ('X', 'None'),
  ('U', 'Unknown')
on conflict (code) do update set name = excluded.name;

insert into core.class_status (code, name, suspends_notations) values
  ('V', 'Valid', false),
  ('S', 'Suspended', true),
  ('W', 'Withdrawn', true)
on conflict (code) do update
  set name = excluded.name,
      suspends_notations = excluded.suspends_notations;

insert into core.ship_status (code, name) values
  ('in_service', 'In Service'),
  ('laid_up', 'Laid Up'),
  ('under_construction', 'Under Construction'),
  ('decommissioned', 'Decommissioned')
on conflict (code) do update set name = excluded.name;

insert into core.certificate_status (code, name) values
  ('V', 'Valid'),
  ('S', 'Suspended'),
  ('W', 'Withdrawn')
on conflict (code) do update set name = excluded.name;

insert into core.certificate_validity_type (code, name) values
  ('F', 'Full Term'),
  ('I', 'Interim'),
  ('S', 'Short Term'),
  ('C', 'Conditional')
on conflict (code) do update set name = excluded.name;

insert into core.certificate_category (code, name) values
  ('IC', 'International Certificates'),
  ('C', 'Conditional'),
  ('SoC', 'Statement of Compliance')
on conflict (code) do update set name = excluded.name;

insert into core.certificate_internal_category (code, name, description) values
  ('CL', 'Classification', 'Certificates of classification issued by the classification society'),
  ('ST', 'Standard', 'Certificates of conformity to particular requirements issued on the authority of the ships''s flag administration'),
  ('SI', 'Statement for Issue', 'Statement issued by RO for the purpose of the issue of the actual certificates by the flag administration'),
  ('DoC', 'Document of Compliance', 'certificates stating that the ships complies with particular requirements even though they are not applicable to the vessel'),
  ('SoC', 'Statement of Compliance', 'statement issued by RO not on behalf of the flag administration'),
  ('OT', 'Other', 'Other certificates')
on conflict (code) do update
  set name = excluded.name,
      description = excluded.description;

insert into core.certificate_action (code, name) values
  ('I', 'Issued'),
  ('EN', 'Endorsed'),
  ('S', 'Statement for Endorsement'),
  ('W', 'Withdrawn'),
  ('EX', 'Extended'),
  ('RI', 'Reissued'),
  ('REG', 'Registered')
on conflict (code) do update set name = excluded.name;

insert into core.survey_audit_status (code, name) values
  ('D', 'Within Due Date'),
  ('O', 'Overdue'),
  ('P', 'Partial'),
  ('B', 'Before Due Date'),
  ('PP', 'Postponed')
on conflict (code) do update set name = excluded.name;

insert into core.finding_type (code, name) values
  ('M', 'Memorandum'),
  ('C', 'Class Condition'),
  ('S', 'Statutory Condition'),
  ('N', 'Non-conformity'),
  ('D', 'Deficiency'),
  ('O', 'Observation'),
  ('R', 'Retroactive Requirement')
on conflict (code) do update set name = excluded.name;

insert into core.finding_status (code, name) values
  ('A', 'Active'),
  ('P', 'Postponed'),
  ('O', 'Overdue'),
  ('C', 'Closed'),
  ('X', 'Voided/Deleted')
on conflict (code) do update set name = excluded.name;

insert into core.classification_society (code, name, is_iacs_member, is_qscs_compliant, is_own_society) values
  ('ABS', 'American Bureau of Shipping', true, true, false),
  ('BV', 'Bureau Veritas', true, true, false),
  ('CCS', 'China Classification Society', true, true, false),
  ('CRS', 'Croatian Register of Shipping', true, true, false),
  ('IRS', 'Indian Register of Shipping', true, true, false),
  ('KR', 'Korean Register of Shipping', true, true, false),
  ('LR', 'Lloyd''s Register of Shipping', true, true, false),
  ('NK', 'Nippon Kaiji Kyokai', true, true, false),
  ('PRS', 'Polish Register of Shipping', true, true, false),
  ('RINA', 'RINA Services S.p.A.', true, true, true),
  ('RS', 'Russian Maritime Register of Shipping', false, false, false),
  ('VL', 'DNV GL', true, true, false),
  ('FLAG', 'Flag Administration', false, false, false)
on conflict (code) do update
  set name = excluded.name,
      is_iacs_member = excluded.is_iacs_member,
      is_qscs_compliant = excluded.is_qscs_compliant,
      is_own_society = excluded.is_own_society;

insert into core.vessel_type_iacs (code, name) values
  ('BC', 'Bulk carrier (all combinations OB, OBO,OO)'),
  ('CT', 'Chemical tanker'),
  ('GC', 'General cargo vessel (including ro-ro cargo, container, reefer, HSC cargo)'),
  ('GT', 'Gas tanker'),
  ('LC', 'Other bulk liquid carrier'),
  ('OT', 'Oil tanker'),
  ('PS', 'Passenger vessel (including Passenger/General cargo, Passenger/ro-ro, Passenger HSC)'),
  ('ZZ', 'Other vessel type')
on conflict (code) do update set name = excluded.name;

insert into core.vessel_type_mms (code, name) values
  ('BC', 'Bulk carrier'),
  ('CH', 'Cargo high speed craft'),
  ('CT', 'Chemical tanker'),
  ('GC', 'Gas carrier'),
  ('MO', 'Mobile offshore drilling unit'),
  ('OC', 'Other cargo ships'),
  ('OT', 'Oil tanker'),
  ('PH', 'Passenger high speed craft'),
  ('PS', 'Passenger ships'),
  ('PR', 'Ro-ro cargo ships'),
  ('YT', 'Yacht / superyacht (>= 24 m)')
on conflict (code) do update set name = excluded.name;

insert into core.certificate_type (code, description) values
  ('AFS', 'Anti-Fouling System'),
  ('BWM', 'Ballast Water Management'),
  ('CL', 'Classification'),
  ('DSC', 'Dynamically Supported Craft Construction and Equipment'),
  ('EU-MRV', 'Monitoring, reporting, and verification of carbon dioxide emissions'),
  ('RECYCL_HKC', 'Inventory of Hazardous Materials'),
  ('HSC', 'High-Speed Craft Safety'),
  ('IBC', 'Fitness for the Carriage of Dangerous Chemicals in Bulk'),
  ('IMSBC', 'International Maritime Solid Bulk Cargoes'),
  ('IGC', 'Fitness for the Carriage of Liquefied Gases in Bulk'),
  ('ILO92', 'ILO92 - Crew Accommodation'),
  ('ILO133', 'ILO133 - Crew Accommodation'),
  ('ILO152', 'ILO152 - Cargo Gear'),
  ('INF', 'Fitness for the Carriage of INF Cargo'),
  ('DOC', 'Safety Management - Company'),
  ('SMC', 'Safety Management - Vessel'),
  ('ISPS', 'Ships and Port Facility Security'),
  ('ISO9001', 'Quality management systems'),
  ('ISO14001', 'Environmental management systems'),
  ('ISO45001', 'Occupational health and safety management system'),
  ('ISO50001', 'Energy management system'),
  ('LL', 'International Convention on Load Lines'),
  ('OPP', 'Oil Pollution Prevention'),
  ('OPP-T', 'Oil Pollution Prevention - Tanker'),
  ('NLS', 'Pollution Prevention for the Carriage of Noxious Liquid Substances in Bulk'),
  ('SPP', 'Sewage Pollution Prevention'),
  ('GPP', 'Garbage Pollution Prevention'),
  ('APP', 'Air Pollution Prevention'),
  ('EE', 'Energy Efficiency'),
  ('FDCS', 'Fuel Oil Consumption Reporting'),
  ('MLC', 'Maritime Labour Convention'),
  ('MODU', 'Code for the Construction and Equipment of Mobile Offshore Drilling Units'),
  ('POLAR', 'International Code for ships Operating in Polar Waters'),
  ('CSS', 'Cargo Ships Safety'),
  ('DG', 'For the Carriage of Dangerous Goods'),
  ('SC', 'Cargo Ships Safety Construction'),
  ('SE', 'Cargo Ships Safety Equipment'),
  ('SR', 'Cargo Ships Safety Radio'),
  ('PSS', 'Passenger Ships Safety'),
  ('SPS', 'Special Purpose Ships Safety'),
  ('TM', 'Tonnage'),
  ('REFCS', 'Refrigerated Cargo System'),
  ('IP', 'Industrial Personnel Safety (SOLAS Ch. XV / IP Code)'),
  ('YACHT_COM', 'Large Commercial Yacht Code (<= 12 pax — REG YC Part A / CYC / MI-103)'),
  ('YACHT_PAX', 'Passenger Yacht Code (13-36 pax — REG YC Part B / PYC)')
on conflict (code) do update set description = excluded.description;

-- ADR-0041: Declarative HSSC/Class endorsement profiles for Full-Term (5-year) certificates
update core.certificate_type set endorsement_profile = 'annual_3_intermediate_1'
 where code in ('CL', 'SC', 'OPP', 'OPP-T', 'NLS', 'APP', 'BWM', 'IBC', 'IGC', 'INF', 'MODU', 'POLAR', 'SPS', 'YACHT_COM');
update core.certificate_type set endorsement_profile = 'annual_3_periodical_1'
 where code in ('SE', 'CSS');
update core.certificate_type set endorsement_profile = 'annual_4'
 where code in ('LL', 'DOC');
update core.certificate_type set endorsement_profile = 'periodical_4'
 where code in ('SR', 'HSC');
update core.certificate_type set endorsement_profile = 'intermediate_1'
 where code in ('SMC', 'ISPS', 'MLC');
update core.certificate_type set endorsement_profile = 'none'
 where code not in (
   'CL', 'SC', 'OPP', 'OPP-T', 'NLS', 'APP', 'BWM', 'IBC', 'IGC', 'INF', 'MODU', 'POLAR', 'SPS', 'YACHT_COM',
   'SE', 'CSS', 'LL', 'DOC', 'SR', 'HSC', 'SMC', 'ISPS', 'MLC'
 );

-- Class certificates (CL, REFCS) and voluntary ISO management certificates are not Flag State statutory delegations
update core.certificate_type set is_statutory = false
 where code in ('CL', 'REFCS', 'ISO9001', 'ISO14001', 'ISO45001', 'ISO50001');
update core.certificate_type set is_statutory = true
 where code not in ('CL', 'REFCS', 'ISO9001', 'ISO14001', 'ISO45001', 'ISO50001');

insert into core.survey_audit_type (code, name, is_scheduled) values
  ('A', 'Annual', true),
  ('F', 'Final', false),
  ('I', 'Initial', false),
  ('In', 'Intermediate', true),
  ('It', 'Interim', false),
  ('O', 'Other', false),
  ('Ad', 'Additional', false),
  ('P', 'Periodical', true),
  ('R', 'Renewal', true)
on conflict (code) do update
  set name = excluded.name,
      is_scheduled = excluded.is_scheduled;

insert into core.survey_audit_catalog (code, name, description, item_kind) values
  ('B', 'Inspection of the outside of the ship''s bottom (DRY)', 'Inspection of the outside of the ship''s bottom (DRY)', 'survey'),
  ('W', 'Inspection of the outside of the ship''s bottom (IWS)', 'Inspection of the outside of the ship''s bottom (IWS)', 'survey'),
  ('T', 'Tailshaft Survey', 'Tailshaft Survey', 'survey'),
  ('T1', 'Tailshaft Survey(No.1)', 'Tailshaft Survey(No.1)', 'survey'),
  ('T2', 'Tailshaft Survey(No.2)', 'Tailshaft Survey(No.2)', 'survey'),
  ('T3', 'Tailshaft Survey(No.3)', 'Tailshaft Survey(No.3)', 'survey'),
  ('T4', 'Tailshaft Survey(No.4)', 'Tailshaft Survey(No.4)', 'survey'),
  ('T5', 'Tailshaft Survey(No.5)', 'Tailshaft Survey(No.5)', 'survey'),
  ('T6', 'Tailshaft Survey(No.6)', 'Tailshaft Survey(No.6)', 'survey'),
  ('Bo', 'Boiler Survey', 'Boiler Survey', 'survey'),
  ('Bo1', 'Boiler Survey(No.1)', 'Boiler Survey(No.1)', 'survey'),
  ('Bo2', 'Boiler Survey(No.2)', 'Boiler Survey(No.2)', 'survey'),
  ('Bo3', 'Boiler Survey(No.3)', 'Boiler Survey(No.3)', 'survey'),
  ('Bo4', 'Boiler Survey(No.4)', 'Boiler Survey(No.4)', 'survey'),
  ('Bo5', 'Boiler Survey(No.5)', 'Boiler Survey(No.5)', 'survey'),
  ('Bo6', 'Boiler Survey(No.6)', 'Boiler Survey(No.6)', 'survey'),
  ('BOT', 'Bottom survey', 'Bottom survey', 'survey')
on conflict (code) do update set
  name = excluded.name,
  description = excluded.description,
  item_kind = excluded.item_kind;

-- IMO HSSC (Harmonized System of Survey and Certification, Res. A.1207(34), 2025) statutory surveys
insert into core.survey_audit_catalog (
  code, name, description, item_kind,
  certificate_type_code, survey_audit_type_code,
  period, window_before, window_after,
  is_statutory, is_mandatory, is_periodical
) values
  -- Cargo Ship Safety Construction (SOLAS Ch. I, Reg. 10)
  ('SC-I', 'Cargo Ship Safety Construction - Initial Survey', 'SOLAS Ch. I Reg. 10(a)(i) initial survey', 'survey', 'SC', 'I', null, null, null, true, true, false),
  ('SC-A', 'Cargo Ship Safety Construction - Annual Survey', 'SOLAS Ch. I Reg. 10(a)(iv) annual survey', 'survey', 'SC', 'A', interval '1 year', interval '3 months', interval '3 months', true, true, true),
  ('SC-In', 'Cargo Ship Safety Construction - Intermediate Survey', 'SOLAS Ch. I Reg. 10(a)(iii) intermediate survey (2nd or 3rd anniversary)', 'survey', 'SC', 'In', interval '5 years', interval '6 months', interval '6 months', true, true, true),
  ('SC-R', 'Cargo Ship Safety Construction - Renewal Survey', 'SOLAS Ch. I Reg. 10(a)(ii) 5-year renewal survey', 'survey', 'SC', 'R', interval '5 years', interval '3 months', interval '0 days', true, true, true),

  -- Cargo Ship Safety Equipment (SOLAS Ch. I, Reg. 8)
  ('SE-I', 'Cargo Ship Safety Equipment - Initial Survey', 'SOLAS Ch. I Reg. 8(a)(i) initial survey', 'survey', 'SE', 'I', null, null, null, true, true, false),
  ('SE-A', 'Cargo Ship Safety Equipment - Annual Survey', 'SOLAS Ch. I Reg. 8(a)(iv) annual survey', 'survey', 'SE', 'A', interval '1 year', interval '3 months', interval '3 months', true, true, true),
  ('SE-P', 'Cargo Ship Safety Equipment - Periodical Survey', 'SOLAS Ch. I Reg. 8(a)(iii) periodical survey (2nd or 3rd anniversary)', 'survey', 'SE', 'P', interval '5 years', interval '6 months', interval '6 months', true, true, true),
  ('SE-R', 'Cargo Ship Safety Equipment - Renewal Survey', 'SOLAS Ch. I Reg. 8(a)(ii) 5-year renewal survey', 'survey', 'SE', 'R', interval '5 years', interval '3 months', interval '0 days', true, true, true),

  -- Cargo Ship Safety Radio (SOLAS Ch. I, Reg. 9)
  ('SR-I', 'Cargo Ship Safety Radio - Initial Survey', 'SOLAS Ch. I Reg. 9(a)(i) initial survey', 'survey', 'SR', 'I', null, null, null, true, true, false),
  ('SR-P', 'Cargo Ship Safety Radio - Periodical Survey', 'SOLAS Ch. I Reg. 9(a)(iii) annual periodical survey', 'survey', 'SR', 'P', interval '1 year', interval '3 months', interval '3 months', true, true, true),
  ('SR-R', 'Cargo Ship Safety Radio - Renewal Survey', 'SOLAS Ch. I Reg. 9(a)(ii) 5-year renewal survey', 'survey', 'SR', 'R', interval '5 years', interval '3 months', interval '0 days', true, true, true),

  -- Combined Cargo Ship Safety Certificate (SOLAS Ch. I, Reg. 12(a)(v))
  ('CSS-I', 'Cargo Ship Safety - Initial Survey', 'SOLAS Ch. I combined Cargo Ship Safety initial survey', 'survey', 'CSS', 'I', null, null, null, true, false, false),
  ('CSS-A', 'Cargo Ship Safety - Annual Survey', 'SOLAS Ch. I combined Cargo Ship Safety annual survey', 'survey', 'CSS', 'A', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('CSS-P', 'Cargo Ship Safety - Periodical Survey', 'SOLAS Ch. I combined Cargo Ship Safety annual periodical survey', 'survey', 'CSS', 'P', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('CSS-In', 'Cargo Ship Safety - Intermediate Survey', 'SOLAS Ch. I combined Cargo Ship Safety intermediate survey', 'survey', 'CSS', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('CSS-R', 'Cargo Ship Safety - Renewal Survey', 'SOLAS Ch. I combined Cargo Ship Safety 5-year renewal survey', 'survey', 'CSS', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- Passenger Ship Safety (SOLAS Ch. I, Reg. 7)
  ('PSS-I', 'Passenger Ship Safety - Initial Survey', 'SOLAS Ch. I Reg. 7(a)(i) initial survey', 'survey', 'PSS', 'I', null, null, null, true, true, false),
  ('PSS-R', 'Passenger Ship Safety - Renewal Survey', 'SOLAS Ch. I Reg. 7(a)(ii) annual renewal survey', 'survey', 'PSS', 'R', interval '1 year', interval '3 months', interval '0 days', true, true, true),

  -- International Load Line (ICLL 1966/1988 Protocol, Art. 14)
  ('LL-I', 'Load Line - Initial Survey', 'ICLL 66/88 Art. 14(1)(a) initial survey', 'survey', 'LL', 'I', null, null, null, true, true, false),
  ('LL-A', 'Load Line - Annual Survey', 'ICLL 66/88 Art. 14(1)(c) annual survey', 'survey', 'LL', 'A', interval '1 year', interval '3 months', interval '3 months', true, true, true),
  ('LL-R', 'Load Line - Renewal Survey', 'ICLL 66/88 Art. 14(1)(b) 5-year renewal survey', 'survey', 'LL', 'R', interval '5 years', interval '3 months', interval '0 days', true, true, true),

  -- Oil Pollution Prevention (MARPOL Annex I, Reg. 6)
  ('OPP-I', 'Oil Pollution Prevention (IOPP) - Initial Survey', 'MARPOL Annex I Reg. 6.1.1 initial survey', 'survey', 'OPP', 'I', null, null, null, true, true, false),
  ('OPP-A', 'Oil Pollution Prevention (IOPP) - Annual Survey', 'MARPOL Annex I Reg. 6.1.4 annual survey', 'survey', 'OPP', 'A', interval '1 year', interval '3 months', interval '3 months', true, true, true),
  ('OPP-In', 'Oil Pollution Prevention (IOPP) - Intermediate Survey', 'MARPOL Annex I Reg. 6.1.3 intermediate survey', 'survey', 'OPP', 'In', interval '5 years', interval '6 months', interval '6 months', true, true, true),
  ('OPP-R', 'Oil Pollution Prevention (IOPP) - Renewal Survey', 'MARPOL Annex I Reg. 6.1.2 5-year renewal survey', 'survey', 'OPP', 'R', interval '5 years', interval '3 months', interval '0 days', true, true, true),

  -- Oil Pollution Prevention - Oil Tankers (MARPOL Annex I, Reg. 6 / Form B)
  ('OPP-T-I', 'Oil Pollution Prevention (Tanker) - Initial Survey', 'MARPOL Annex I Reg. 6.1.1 tanker initial survey', 'survey', 'OPP-T', 'I', null, null, null, true, false, false),
  ('OPP-T-A', 'Oil Pollution Prevention (Tanker) - Annual Survey', 'MARPOL Annex I Reg. 6.1.4 tanker annual survey', 'survey', 'OPP-T', 'A', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('OPP-T-In', 'Oil Pollution Prevention (Tanker) - Intermediate Survey', 'MARPOL Annex I Reg. 6.1.3 tanker intermediate survey', 'survey', 'OPP-T', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('OPP-T-R', 'Oil Pollution Prevention (Tanker) - Renewal Survey', 'MARPOL Annex I Reg. 6.1.2 tanker 5-year renewal survey', 'survey', 'OPP-T', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- Noxious Liquid Substances in Bulk (MARPOL Annex II, Reg. 8)
  ('NLS-I', 'Noxious Liquid Substances (NLS) - Initial Survey', 'MARPOL Annex II Reg. 8.1.1 initial survey', 'survey', 'NLS', 'I', null, null, null, true, false, false),
  ('NLS-A', 'Noxious Liquid Substances (NLS) - Annual Survey', 'MARPOL Annex II Reg. 8.1.4 annual survey', 'survey', 'NLS', 'A', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('NLS-In', 'Noxious Liquid Substances (NLS) - Intermediate Survey', 'MARPOL Annex II Reg. 8.1.3 intermediate survey', 'survey', 'NLS', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('NLS-R', 'Noxious Liquid Substances (NLS) - Renewal Survey', 'MARPOL Annex II Reg. 8.1.2 5-year renewal survey', 'survey', 'NLS', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- Sewage Pollution Prevention (MARPOL Annex IV, Reg. 4)
  ('SPP-I', 'Sewage Pollution Prevention (ISPP) - Initial Survey', 'MARPOL Annex IV Reg. 4.1.1 initial survey', 'survey', 'SPP', 'I', null, null, null, true, false, false),
  ('SPP-R', 'Sewage Pollution Prevention (ISPP) - Renewal Survey', 'MARPOL Annex IV Reg. 4.1.2 5-year renewal survey', 'survey', 'SPP', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- Air Pollution Prevention (MARPOL Annex VI, Reg. 5)
  ('APP-I', 'Air Pollution Prevention (IAPP) - Initial Survey', 'MARPOL Annex VI Reg. 5.1.1 initial survey', 'survey', 'APP', 'I', null, null, null, true, true, false),
  ('APP-A', 'Air Pollution Prevention (IAPP) - Annual Survey', 'MARPOL Annex VI Reg. 5.1.4 annual survey', 'survey', 'APP', 'A', interval '1 year', interval '3 months', interval '3 months', true, true, true),
  ('APP-In', 'Air Pollution Prevention (IAPP) - Intermediate Survey', 'MARPOL Annex VI Reg. 5.1.3 intermediate survey', 'survey', 'APP', 'In', interval '5 years', interval '6 months', interval '6 months', true, true, true),
  ('APP-R', 'Air Pollution Prevention (IAPP) - Renewal Survey', 'MARPOL Annex VI Reg. 5.1.2 5-year renewal survey', 'survey', 'APP', 'R', interval '5 years', interval '3 months', interval '0 days', true, true, true),

  -- Energy Efficiency (MARPOL Annex VI, Reg. 5.4)
  ('EE-I', 'International Energy Efficiency (IEE) - Initial Survey', 'MARPOL Annex VI Reg. 5.4.1 initial verification survey', 'survey', 'EE', 'I', null, null, null, true, true, false),

  -- Carriage of Dangerous Chemicals in Bulk (IBC Code / MARPOL Annex II / SOLAS Ch. VII)
  ('IBC-I', 'Chemical Tanker Fitness (IBC) - Initial Survey', 'IBC Code Sec. 1.5.2.1.1 initial survey', 'survey', 'IBC', 'I', null, null, null, true, false, false),
  ('IBC-A', 'Chemical Tanker Fitness (IBC) - Annual Survey', 'IBC Code Sec. 1.5.2.1.4 annual survey', 'survey', 'IBC', 'A', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('IBC-In', 'Chemical Tanker Fitness (IBC) - Intermediate Survey', 'IBC Code Sec. 1.5.2.1.3 intermediate survey', 'survey', 'IBC', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('IBC-R', 'Chemical Tanker Fitness (IBC) - Renewal Survey', 'IBC Code Sec. 1.5.2.1.2 5-year renewal survey', 'survey', 'IBC', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- Carriage of Liquefied Gases in Bulk (IGC Code / SOLAS Ch. VII)
  ('IGC-I', 'Gas Carrier Fitness (IGC) - Initial Survey', 'IGC Code Sec. 1.4.2.1.1 initial survey', 'survey', 'IGC', 'I', null, null, null, true, false, false),
  ('IGC-A', 'Gas Carrier Fitness (IGC) - Annual Survey', 'IGC Code Sec. 1.4.2.1.4 annual survey', 'survey', 'IGC', 'A', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('IGC-In', 'Gas Carrier Fitness (IGC) - Intermediate Survey', 'IGC Code Sec. 1.4.2.1.3 intermediate survey', 'survey', 'IGC', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('IGC-R', 'Gas Carrier Fitness (IGC) - Renewal Survey', 'IGC Code Sec. 1.4.2.1.2 5-year renewal survey', 'survey', 'IGC', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- High-Speed Craft Safety (SOLAS Ch. X / HSC Code)
  ('HSC-I', 'High-Speed Craft Safety - Initial Survey', 'HSC Code Sec. 1.5.1.1 initial survey', 'survey', 'HSC', 'I', null, null, null, true, false, false),
  ('HSC-P', 'High-Speed Craft Safety - Periodical Survey', 'HSC Code Sec. 1.5.1.3 annual periodical survey', 'survey', 'HSC', 'P', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('HSC-R', 'High-Speed Craft Safety - Renewal Survey', 'HSC Code Sec. 1.5.1.2 5-year renewal survey', 'survey', 'HSC', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- Dynamically Supported Craft (Res. A.373(X))
  ('DSC-I', 'Dynamically Supported Craft - Initial Survey', 'Res. A.373(X) Sec. 1.5.1.1 initial survey', 'survey', 'DSC', 'I', null, null, null, true, false, false),
  ('DSC-P', 'Dynamically Supported Craft - Periodical Survey', 'Res. A.373(X) Sec. 1.5.1.3 annual periodical survey', 'survey', 'DSC', 'P', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('DSC-R', 'Dynamically Supported Craft - Renewal Survey', 'Res. A.373(X) Sec. 1.5.1.2 renewal survey', 'survey', 'DSC', 'R', interval '1 year', interval '3 months', interval '0 days', true, false, true),

  -- Special Purpose Ships Safety (SPS Code / Res. MSC.266(84))
  ('SPS-I', 'Special Purpose Ship Safety - Initial Survey', '2008 SPS Code Ch. 1 initial survey', 'survey', 'SPS', 'I', null, null, null, true, false, false),
  ('SPS-A', 'Special Purpose Ship Safety - Annual Survey', '2008 SPS Code Ch. 1 annual survey', 'survey', 'SPS', 'A', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('SPS-In', 'Special Purpose Ship Safety - Intermediate Survey', '2008 SPS Code Ch. 1 intermediate survey', 'survey', 'SPS', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('SPS-P', 'Special Purpose Ship Safety - Periodical Survey', '2008 SPS Code Ch. 1 periodical equipment/radio survey', 'survey', 'SPS', 'P', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('SPS-R', 'Special Purpose Ship Safety - Renewal Survey', '2008 SPS Code Ch. 1 5-year renewal survey', 'survey', 'SPS', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- Mobile Offshore Drilling Units (2009 MODU Code)
  ('MODU-I', 'MODU Safety - Initial Survey', '2009 MODU Code Sec. 1.6.1.1 initial survey', 'survey', 'MODU', 'I', null, null, null, true, false, false),
  ('MODU-A', 'MODU Safety - Annual Survey', '2009 MODU Code Sec. 1.6.1.4 annual survey', 'survey', 'MODU', 'A', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('MODU-In', 'MODU Safety - Intermediate Survey', '2009 MODU Code Sec. 1.6.1.3 intermediate survey', 'survey', 'MODU', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('MODU-P', 'MODU Safety - Periodical Survey', '2009 MODU Code Sec. 1.6.1.5 periodical survey', 'survey', 'MODU', 'P', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('MODU-R', 'MODU Safety - Renewal Survey', '2009 MODU Code Sec. 1.6.1.2 5-year renewal survey', 'survey', 'MODU', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- Polar Ship Certificate (Polar Code / SOLAS Ch. XIV)
  ('POLAR-I', 'Polar Ship - Initial Survey', 'Polar Code Part I-A Sec. 1.3 initial survey', 'survey', 'POLAR', 'I', null, null, null, true, false, false),
  ('POLAR-A', 'Polar Ship - Annual Survey', 'Polar Code Part I-A Sec. 1.3 annual survey', 'survey', 'POLAR', 'A', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('POLAR-In', 'Polar Ship - Intermediate Survey', 'Polar Code Part I-A Sec. 1.3 intermediate survey', 'survey', 'POLAR', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('POLAR-P', 'Polar Ship - Periodical Survey', 'Polar Code Part I-A Sec. 1.3 periodical survey', 'survey', 'POLAR', 'P', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('POLAR-R', 'Polar Ship - Renewal Survey', 'Polar Code Part I-A Sec. 1.3 renewal survey', 'survey', 'POLAR', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- Industrial Personnel Safety (SOLAS Ch. XV / IP Code, Res. MSC.527(106) & Res. A.1207(34) Annex 5)
  ('IP-I', 'Industrial Personnel Safety (IP Code) - Initial Survey', 'SOLAS Ch. XV / IP Code Part I Reg. 5 initial survey', 'survey', 'IP', 'I', null, null, null, true, false, false),
  ('IP-A', 'Industrial Personnel Safety (IP Code) - Annual Survey', 'SOLAS Ch. XV / IP Code Part I Reg. 5 annual survey', 'survey', 'IP', 'A', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('IP-In', 'Industrial Personnel Safety (IP Code) - Intermediate Survey', 'SOLAS Ch. XV / IP Code Part I Reg. 5 intermediate survey', 'survey', 'IP', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('IP-P', 'Industrial Personnel Safety (IP Code) - Periodical Survey', 'SOLAS Ch. XV / IP Code Part I Reg. 5 periodical survey', 'survey', 'IP', 'P', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('IP-R', 'Industrial Personnel Safety (IP Code) - Renewal Survey', 'SOLAS Ch. XV / IP Code Part I Reg. 5 5-year renewal survey', 'survey', 'IP', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- Ballast Water Management (BWM Convention, Reg. E-1)
  ('BWM-I', 'Ballast Water Management - Initial Survey', 'BWM Convention Reg. E-1.1.1 initial survey', 'survey', 'BWM', 'I', null, null, null, true, true, false),
  ('BWM-A', 'Ballast Water Management - Annual Survey', 'BWM Convention Reg. E-1.1.4 annual survey', 'survey', 'BWM', 'A', interval '1 year', interval '3 months', interval '3 months', true, true, true),
  ('BWM-In', 'Ballast Water Management - Intermediate Survey', 'BWM Convention Reg. E-1.1.3 intermediate survey', 'survey', 'BWM', 'In', interval '5 years', interval '6 months', interval '6 months', true, true, true),
  ('BWM-R', 'Ballast Water Management - Renewal Survey', 'BWM Convention Reg. E-1.1.2 5-year renewal survey', 'survey', 'BWM', 'R', interval '5 years', interval '3 months', interval '0 days', true, true, true),
  ('BWM-Ad', 'Ballast Water Management - Additional Survey', 'BWM Convention Reg. E-1.1.5 additional survey after change, replacement or significant repair', 'survey', 'BWM', 'Ad', null, null, null, false, false, false),

  -- Anti-Fouling System (AFS Convention, Annex 4 Reg. 1)
  ('AFS-I', 'Anti-Fouling System (AFS) - Initial Survey', 'AFS Convention Annex 4 Reg. 1(1)(a) initial survey', 'survey', 'AFS', 'I', null, null, null, true, true, false),

  -- Safe and Environmentally Sound Recycling of Ships (Hong Kong Convention, Reg. 10)
  ('HKC-I', 'Inventory of Hazardous Materials (HKC) - Initial Survey', 'HKC Reg. 10.1.1 initial survey', 'survey', 'RECYCL_HKC', 'I', null, null, null, true, false, false),
  ('HKC-R', 'Inventory of Hazardous Materials (HKC) - Renewal Survey', 'HKC Reg. 10.1.2 5-year renewal survey', 'survey', 'RECYCL_HKC', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),
  ('HKC-F', 'Inventory of Hazardous Materials (HKC) - Final Survey', 'HKC Reg. 10.1.4 final survey prior to recycling', 'survey', 'RECYCL_HKC', 'F', null, null, null, true, false, false),

  -- Carriage of Dangerous Goods & INF Cargo (SOLAS Ch. II-2 Reg. 19 / Ch. VII)
  ('DG-I', 'Carriage of Dangerous Goods - Initial Survey', 'SOLAS II-2 Reg. 19 initial compliance survey', 'survey', 'DG', 'I', null, null, null, true, false, false),
  ('DG-R', 'Carriage of Dangerous Goods - Renewal Survey', 'SOLAS II-2 Reg. 19 5-year renewal survey', 'survey', 'DG', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),
  ('INF-I', 'Carriage of INF Cargo - Initial Survey', 'INF Code Ch. 1 initial fitness survey', 'survey', 'INF', 'I', null, null, null, true, false, false),
  ('INF-R', 'Carriage of INF Cargo - Renewal Survey', 'INF Code Ch. 1 5-year renewal survey', 'survey', 'INF', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),

  -- International Tonnage (ITC 1969)
  ('TM-I', 'International Tonnage (ITC 69) - Initial Survey', 'ITC 1969 Art. 7 initial tonnage measurement survey', 'survey', 'TM', 'I', null, null, null, true, true, false),

  -- Classification & Class Notation Surveys (IACS UR Z / Class Rules)
  ('CL-I', 'Classification - Initial Survey', 'Class Rules / IACS UR Z1 initial classification survey for newbuilding or admission to class', 'survey', 'CL', 'I', null, null, null, false, true, false),
  ('CL-A', 'Classification - Annual Survey', 'Class Rules / IACS UR Z7 annual hull and machinery class survey', 'survey', 'CL', 'A', interval '1 year', interval '3 months', interval '3 months', false, true, true),
  ('CL-In', 'Classification - Intermediate Survey', 'Class Rules / IACS UR Z7 intermediate class survey (2nd or 3rd annual survey)', 'survey', 'CL', 'In', interval '5 years', interval '6 months', interval '6 months', false, true, true),
  ('CL-R', 'Classification - Special Survey (Renewal)', 'Class Rules / IACS UR Z7 5-year special hull and machinery class renewal survey', 'survey', 'CL', 'R', interval '5 years', interval '3 months', interval '0 days', false, true, true),
  ('CL-Ad', 'Classification - Occasional / Additional Survey', 'Occasional class survey for damage, repair, modification, or Condition of Class clearance', 'survey', 'CL', 'Ad', null, null, null, false, false, false),
  ('CL-O', 'Classification - Other Class Survey', 'Other non-routine classification survey or attendance', 'survey', 'CL', 'O', null, null, null, false, false, false),
  ('CL-EXT-A', 'Classification - Renewal Extension Survey (Annual Scope, IACS PR1C)', 'IACS PR1C / UR Z7 general examination to the scope of an annual survey required prior to 3-month postponement of special/renewal survey under exceptional circumstances', 'survey', 'CL', null, null, null, null, false, false, false),


  -- Additional Class Notation / Appliance Surveys (linked to REFCS & ILO152)
  ('REFCS-I', 'Refrigerated Cargo Installation - Initial Survey', 'Class REFCS initial installation, insulation, and cooling test survey', 'survey', 'REFCS', 'I', null, null, null, false, false, false),
  ('REFCS-A', 'Refrigerated Cargo Installation - Annual Survey', 'Class REFCS annual refrigerating machinery and hold survey', 'survey', 'REFCS', 'A', interval '1 year', interval '3 months', interval '3 months', false, false, true),
  ('REFCS-R', 'Refrigerated Cargo Installation - Renewal Survey', 'Class REFCS 5-year special renewal survey', 'survey', 'REFCS', 'R', interval '5 years', interval '3 months', interval '0 days', false, false, true),
  ('CG-I', 'Cargo Gear & Lifting Appliances - Initial Survey', 'ILO 152 / Class initial load test and thorough examination of derricks/cranes', 'survey', 'ILO152', 'I', null, null, null, false, false, false),
  ('CG-A', 'Cargo Gear & Lifting Appliances - Annual Survey', 'ILO 152 / Class annual thorough examination of lifting appliances and loose gear', 'survey', 'ILO152', 'A', interval '1 year', interval '3 months', interval '3 months', false, false, true),
  ('CG-R', 'Cargo Gear & Lifting Appliances - 5-Year Renewal Test', 'ILO 152 / Class 5-year proof load test and thorough examination', 'survey', 'ILO152', 'R', interval '5 years', interval '3 months', interval '0 days', false, false, true),

  -- ISM Document of Compliance (DOC) Company Audits
  ('DOC-It', 'Document of Compliance (DOC) - Interim Audit', 'ISM Code Part B Sec. 14.1 interim company DOC verification audit', 'doc', 'DOC', 'It', null, null, null, true, false, false),
  ('DOC-I', 'Document of Compliance (DOC) - Initial Audit', 'ISM Code Part B Sec. 13.2 initial company DOC verification audit', 'doc', 'DOC', 'I', null, null, null, true, false, false),
  ('DOC-A', 'Document of Compliance (DOC) - Annual Audit', 'ISM Code Part B Sec. 13.4 annual company DOC verification audit', 'doc', 'DOC', 'A', interval '1 year', interval '3 months', interval '3 months', true, false, true),
  ('DOC-R', 'Document of Compliance (DOC) - Renewal Audit', 'ISM Code Part B Sec. 13.10 5-year renewal company DOC audit', 'doc', 'DOC', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),
  ('DOC-Ad', 'Document of Compliance (DOC) - Additional Audit', 'ISM Code additional company DOC verification audit', 'doc', 'DOC', 'Ad', null, null, null, true, false, false),
  -- Shipboard statutory audits (ADR-0029 Phase 2, item_kind = 'audit')
  ('SMC-It', 'Safety Management Certificate (SMC) - Interim Audit', 'ISM Code Part B Sec. 14.2 interim shipboard SMC audit', 'audit', 'SMC', 'It', null, null, null, true, false, false),
  ('SMC-I', 'Safety Management Certificate (SMC) - Initial Audit', 'ISM Code Part B Sec. 13.7 initial shipboard SMC audit', 'audit', 'SMC', 'I', null, null, null, true, false, false),
  ('SMC-In', 'Safety Management Certificate (SMC) - Intermediate Audit', 'ISM Code Part B Sec. 13.8 intermediate shipboard SMC audit', 'audit', 'SMC', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('SMC-R', 'Safety Management Certificate (SMC) - Renewal Audit', 'ISM Code Part B Sec. 13.10 5-year renewal shipboard SMC audit', 'audit', 'SMC', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),
  ('ISPS-I', 'International Ship Security Certificate (ISSC) - Initial Audit', 'ISPS Code Part A Sec. 19.1.1.1 initial ship security verification', 'audit', 'ISPS', 'I', null, null, null, true, false, false),
  ('ISPS-In', 'International Ship Security Certificate (ISSC) - Intermediate Audit', 'ISPS Code Part A Sec. 19.1.1.3 intermediate ship security verification', 'audit', 'ISPS', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('ISPS-R', 'International Ship Security Certificate (ISSC) - Renewal Audit', 'ISPS Code Part A Sec. 19.1.1.2 5-year renewal ship security verification', 'audit', 'ISPS', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true),
  ('MLC-I', 'Maritime Labour Certificate (MLC) - Initial Inspection', 'MLC 2006 Standard A5.1.3 initial maritime labour inspection', 'audit', 'MLC', 'I', null, null, null, true, false, false),
  ('MLC-In', 'Maritime Labour Certificate (MLC) - Intermediate Inspection', 'MLC 2006 Standard A5.1.3 intermediate maritime labour inspection', 'audit', 'MLC', 'In', interval '5 years', interval '6 months', interval '6 months', true, false, true),
  ('MLC-R', 'Maritime Labour Certificate (MLC) - Renewal Inspection', 'MLC 2006 Standard A5.1.3 5-year renewal maritime labour inspection', 'audit', 'MLC', 'R', interval '5 years', interval '3 months', interval '0 days', true, false, true)
on conflict (code) do update set
  name = excluded.name,
  description = excluded.description,
  item_kind = excluded.item_kind,
  certificate_type_code = excluded.certificate_type_code,
  survey_audit_type_code = excluded.survey_audit_type_code,
  period = excluded.period,
  window_before = excluded.window_before,
  window_after = excluded.window_after,
  is_statutory = excluded.is_statutory,
  is_mandatory = excluded.is_mandatory,
  is_periodical = excluded.is_periodical;

insert into core.checklist_result (
  code, description, outcome, requires_remark, requires_finding, credits_breakdown_item, sort_order
) values
  ('N',  'Not inspected (item will be listed as "pending" in the Ship Status)', 'not_examined', false, false, false, 10),
  ('PI', 'Partially inspected (item will be listed as "partially inspected" in the Ship Status)', 'not_examined', true, false, false, 20),
  ('X',  'Inspected and found in order (or Yes if the item requires a Yes/No answer)', 'satisfactory', false, false, true, 30),
  ('R',  'Repaired, to be detailed in the narrative form', 'satisfactory', true, false, true, 40),
  ('D',  'Damaged and/or deficient, to be detailed in the narrative form', 'deficient', true, true, false, 50),
  ('NA', 'Not Applicable (not required by the rules or considered not necessary by the Surveyor when allowed by rules)', 'not_applicable', true, false, false, 60),
  ('NS', 'Not requested by the rules or not fitted on board', 'not_applicable', false, false, false, 70),
  ('OS', 'Out of Service (not in service)', 'not_applicable', true, false, false, 80)
on conflict (code) do update set
  description = excluded.description,
  outcome = excluded.outcome,
  requires_remark = excluded.requires_remark,
  requires_finding = excluded.requires_finding,
  credits_breakdown_item = excluded.credits_breakdown_item,
  sort_order = excluded.sort_order;

-- Class notation groups, rendering rules, and RINA 2026 catalogue are seeded in 012_class_notations.sql

insert into core.flag (code, name, fullname, is_hssc) values
  ('PA', 'Panama', 'Republic of Panama', true),
  ('LR', 'Liberia', 'Republic of Liberia', true),
  ('SG', 'Singapore', 'Republic of Singapore', true),
  ('MH', 'Marshall Islands', 'Republic of the Marshall Islands', true),
  ('HK', 'Hong Kong', 'Hong Kong, China', true),
  ('CN', 'China', 'People''s Republic of China', true),
  ('BS', 'Bahamas', 'Commonwealth of The Bahamas', true),
  ('MT', 'Malta', 'Republic of Malta', true),
  ('CY', 'Cyprus', 'Republic of Cyprus', true)
on conflict (code) do update set
  name = excluded.name,
  fullname = excluded.fullname,
  is_hssc = excluded.is_hssc;

-- ---------------------------------------------------------------------------
-- Surveyor Qualification Matrix reference catalog (Class, Class Modules, Statutory)
-- ---------------------------------------------------------------------------

insert into qual.matrix_column (section, code, group_label, label, survey_audit_type_codes, sort_order) values
  -- Grid 1: Class
  ('class', 'NB_HULL',      'New Building',     'Hull',         array['I'],      10),
  ('class', 'NB_MACHINERY', 'New Building',     'Machinery',    array['I'],      20),
  ('class', 'FIS_ANNUAL',   'Fleet In Service', 'Annual',       array['A'],      30),
  ('class', 'FIS_INTERM',   'Fleet In Service', 'Intermediate', array['In'],     40),
  ('class', 'FIS_SPECIAL',  'Fleet In Service', 'Special',      array['R'],      50),
  -- Grid 2: Class Specific Modules
  ('class_module', 'MODULE', null, 'Authorized', array['A', 'In', 'R', 'I', 'O', 'Ad'], 10),
  -- Grid 3: Statutory
  ('statutory', 'INITIAL',      null, 'Initial',                   array['I'],        10),
  ('statutory', 'ANNUAL',       null, 'Annual',                    array['A'],        20),
  ('statutory', 'INTERMEDIATE', null, 'Intermediate / Periodical', array['In', 'P'],  30),
  ('statutory', 'RENEWAL',      null, 'Renewal',                   array['R'],        40),
  -- Grid 4: Auditor Qualification (ISM, ISPS, MLC)
  ('auditor', 'AUTHORIZED',     null, 'Authorized',                array['A', 'In', 'R', 'I', 'O', 'Ad'], 10),
  -- Grid 5: Plan Approval Qualification (RO Code App. 2 A2.2 Modules x A2.3 Ship-Type Scopes)
  ('plan_approval', 'CONVENTIONAL', 'Ship-Type Scope', 'Conventional',      array['I', 'A', 'In', 'R', 'O', 'Ad'], 10),
  ('plan_approval', 'BULK_OIL',     'Ship-Type Scope', 'Bulk & Oil (ESP)',  array['I', 'A', 'In', 'R', 'O', 'Ad'], 20),
  ('plan_approval', 'CHEM_GAS',     'Ship-Type Scope', 'Chem & Gas',        array['I', 'A', 'In', 'R', 'O', 'Ad'], 30),
  ('plan_approval', 'PASSENGER',    'Ship-Type Scope', 'Passenger',         array['I', 'A', 'In', 'R', 'O', 'Ad'], 40),
  ('plan_approval', 'YACHT',        'Ship-Type Scope', 'Yacht',             array['I', 'A', 'In', 'R', 'O', 'Ad'], 50),
  ('plan_approval', 'OFFSHORE',     'Ship-Type Scope', 'Offshore Units',    array['I', 'A', 'In', 'R', 'O', 'Ad'], 60),
  -- Grid 6: Materials, Components & Testing (IACS UR W/M/E/Z17 & EU MED Mod. B/D/E/F/G)
  ('materials_testing', 'WORKS_APPROVAL',  null, 'Works / QMS Audit (Mod. D/E)', array['I', 'A', 'In', 'R', 'O', 'Ad'], 10),
  ('materials_testing', 'PRODUCT_INSPECT', null, 'Product / Unit Test (Mod. F/G)', array['I', 'A', 'In', 'R', 'O', 'Ad'], 20),
  ('materials_testing', 'TYPE_APPROVAL',   null, 'Type Approval (Mod. B)',        array['I', 'A', 'In', 'R', 'O', 'Ad'], 30),
  -- Grid 7: Technical (legacy/extensible custom technical authorizations)
  ('technical', 'AUTHORIZED',   null, 'Authorized',                array['A', 'In', 'R', 'I', 'O', 'Ad'], 10)
on conflict (section, code) do update set
  group_label = excluded.group_label,
  label = excluded.label,
  survey_audit_type_codes = excluded.survey_audit_type_codes,
  sort_order = excluded.sort_order;

insert into qual.matrix_row (
  code, section, label, description, sort_order,
  vessel_type_iacs_codes, vessel_type_mms_codes,
  certificate_type_code, survey_catalog_codes, reverification_months, active
) values
  -- Grid 1: Class (8 active vessel groups per RO Code App. 2 A2.3 & IACS PR 7)
  ('GEN',   'class', 'GEN',   'General cargo, ro-ro, container & other conventional ships', 10, array['GC', 'ZZ'], array['OC', 'PR'], null, '{}', null, true),
  ('BULK',  'class', 'BULK',  'Bulk carriers (including ESP — RO Code App. 2 A2.3.7)', 20, array['BC'], array['BC'], null, '{}', 36, true),
  ('OIL',   'class', 'OIL',   'Oil & bulk liquid tankers (including ESP — RO Code App. 2 A2.3.6)', 30, array['OT', 'LC'], array['OT'], null, '{}', 36, true),
  ('CHEM',  'class', 'CHEM',  'Chemical tankers (IBC Code / ESP — RO Code App. 2 A2.3.9)', 40, array['CT'], array['CT'], null, '{}', 36, true),
  ('GAS',   'class', 'GAS',   'Liquefied gas carriers (IGC Code — RO Code App. 2 A2.3.8)', 50, array['GT'], array['GC'], null, '{}', 36, true),
  ('PAX',   'class', 'PAX',   'Passenger & ro-ro passenger ships (RO Code App. 2 A2.3.5)', 60, array['PS'], array['PS'], null, '{}', 36, true),
  ('HSC',   'class', 'HSC',   'High-Speed Craft (cargo & passenger)', 70, '{}', array['CH', 'PH'], null, '{}', 36, true),
  ('MODU',  'class', 'MODU',  'Mobile Offshore Drilling Units (MODU Code)', 80, '{}', array['MO'], null, '{}', 36, true),
  ('YACHT', 'class', 'YACHT', 'Yachts & superyachts (>= 24 m, private & commercial)', 85, '{}', array['YT'], null, '{}', 36, true),

  -- Grid 2: Class Specific Modules (5 modules)
  ('BOILER', 'class_module', 'Boiler', 'Main and auxiliary boiler surveys', 10, '{}', '{}', null, array['Bo', 'Bo1', 'Bo2', 'Bo3', 'Bo4', 'Bo5', 'Bo6'], null, true),
  ('SHAFT',  'class_module', 'Shaft',  'Tailshaft / screwshaft surveys', 20, '{}', '{}', null, array['T', 'T1', 'T2', 'T3', 'T4', 'T5', 'T6'], null, true),
  ('DD',     'class_module', 'DD',     'Dry Docking / outside of ship bottom survey', 30, '{}', '{}', null, array['B', 'BOT'], null, true),
  ('IWS',           'class_module', 'IWS',                       'In-Water Survey (UWILD)', 40, '{}', '{}', null, array['W'], null, true),
  ('REFCS',         'class_module', 'Refrigerated Cargo System', 'Refrigerated cargo installation surveys', 50, '{}', '{}', 'REFCS', array['REFCS-I', 'REFCS-A', 'REFCS-R'], null, true),
  ('REMOTE_SURVEY', 'class_module', 'Remote Survey',             'Remote survey delivery endorsement (IACS UR Z29 — paired with technical scope)', 60, '{}', '{}', null, '{}', 36, true),
  ('CYBER_E26',     'class_module', 'Cyber Resilience (UR E26)', 'Shipboard cyber resilience NB & in-service verification (IACS UR E26)', 70, '{}', '{}', null, '{}', 36, true),

  -- Grid 3: Statutory (18 conventions/codes)
  ('TON',         'statutory', 'TON',         'International Tonnage (ITC 1969)', 10, '{}', '{}', 'TM', '{}', null, true),
  ('LL',          'statutory', 'LL',          'International Load Line (ICLL 66/88)', 20, '{}', '{}', 'LL', '{}', null, true),
  ('PSS',         'statutory', 'PSS',         'Passenger Ship Safety (SOLAS Ch. I)', 30, '{}', '{}', 'PSS', '{}', 36, true),
  ('SC',          'statutory', 'SC',          'Cargo Ship Safety Construction (SOLAS Ch. I)', 40, '{}', '{}', 'SC', '{}', null, true),
  ('SE',          'statutory', 'SE',          'Cargo Ship Safety Equipment (SOLAS Ch. I)', 50, '{}', '{}', 'SE', '{}', null, true),
  ('SR',          'statutory', 'SR',          'Cargo Ship Safety Radio (SOLAS Ch. I)', 60, '{}', '{}', 'SR', '{}', null, true),
  ('IOPP',        'statutory', 'IOPP',        'International Oil Pollution Prevention (MARPOL Annex I)', 70, '{}', '{}', 'OPP', '{}', null, true),
  ('IOPP_TANKER', 'statutory', 'IOPP-Tanker', 'Oil Pollution Prevention - Tankers (MARPOL Annex I Form B)', 80, '{}', '{}', 'OPP-T', '{}', 36, true),
  ('NLS',         'statutory', 'NLS',         'Noxious Liquid Substances in Bulk (MARPOL Annex II)', 90, '{}', '{}', 'NLS', '{}', 36, true),
  ('ISPP',        'statutory', 'ISPP',        'International Sewage Pollution Prevention (MARPOL Annex IV)', 100, '{}', '{}', 'SPP', '{}', null, true),
  ('IAPP',        'statutory', 'IAPP',        'International Air Pollution Prevention (MARPOL Annex VI)', 110, '{}', '{}', 'APP', '{}', null, true),
  ('AFS',         'statutory', 'AFS',         'Anti-Fouling System (AFS Convention)', 120, '{}', '{}', 'AFS', '{}', null, true),
  ('BWM',         'statutory', 'BWM',         'Ballast Water Management (BWM Convention)', 130, '{}', '{}', 'BWM', '{}', null, true),
  ('IGC',         'statutory', 'IGC',         'Liquefied Gases in Bulk (IGC Code)', 140, '{}', '{}', 'IGC', '{}', 36, true),
  ('IBC',         'statutory', 'IBC',         'Dangerous Chemicals in Bulk (IBC Code CoF — RO Code App. 2 A2.3.9)', 145, '{}', '{}', 'IBC', '{}', 36, true),
  ('DG',          'statutory', 'DG',          'Carriage of Dangerous Goods (SOLAS II-2 Reg. 19)', 150, '{}', '{}', 'DG', '{}', null, true),
  ('IMSBC',       'statutory', 'IMSBC',       'International Maritime Solid Bulk Cargoes (IMSBC Code)', 160, '{}', '{}', 'IMSBC', '{}', null, true),
  ('IGF',         'statutory', 'IGF',         'Ships Using Gases or Low-Flashpoint Fuels (IGF Code)', 170, '{}', '{}', null, '{}', 36, true),
  ('POLAR',       'statutory', 'POLAR',       'Ships Operating in Polar Waters (Polar Code)', 180, '{}', '{}', 'POLAR', '{}', 36, true),
  ('YACHT_COM',   'statutory', 'YACHT-COM',   'Large Commercial Yacht Code (<= 12 pax — REG YC Part A / CYC / MI-103)', 190, '{}', '{}', 'YACHT_COM', '{}', 36, true),
  ('YACHT_PAX',   'statutory', 'YACHT-PAX',   'Passenger Yacht Code (13–36 pax — REG YC Part B / PYC)', 200, '{}', '{}', 'YACHT_PAX', '{}', 36, true),

  -- Grid 4: Auditor Qualification (3 rows — ISM, ISPS, MLC)
  ('ISM',         'auditor', 'ISM',           'ISM Code Auditing (DOC/SMC)', 10, '{}', '{}', null, '{}', 36, true),
  ('ISPS',        'auditor', 'ISPS',          'ISPS Code Ship Security Verification', 20, '{}', '{}', null, '{}', 36, true),
  ('MLC',         'auditor', 'MLC',           'MLC 2006 Maritime Labour Inspection', 30, '{}', '{}', null, '{}', 36, true),

  -- Grid 5: Plan Approval Qualification (RO Code App. 2 A2.2 Modules 2A-2L x A2.3 Ship-Type Scopes)
  ('PA_2A',       'plan_approval', 'PA 2A: Hull Structure',              'Plan Approval Module 2A — Hull structure (RO Code App. 2 A2.2)', 10, '{}', '{}', null, '{}', 36, true),
  ('PA_2B',       'plan_approval', 'PA 2B: Machinery Systems',           'Plan Approval Module 2B — Machinery systems (RO Code App. 2 A2.2)', 20, '{}', '{}', null, '{}', 36, true),
  ('PA_2C',       'plan_approval', 'PA 2C: Subdivision & Stability',     'Plan Approval Module 2C — Subdivision and stability (RO Code App. 2 A2.2)', 30, '{}', '{}', null, '{}', 36, true),
  ('PA_2D',       'plan_approval', 'PA 2D: Load Line',                   'Plan Approval Module 2D — Load line freeboard & conditions of assignment (RO Code App. 2 A2.2)', 40, '{}', '{}', null, '{}', 36, true),
  ('PA_2E',       'plan_approval', 'PA 2E: Tonnage',                     'Plan Approval Module 2E — Tonnage measurement & computation (RO Code App. 2 A2.2)', 50, '{}', '{}', null, '{}', 36, true),
  ('PA_2F',       'plan_approval', 'PA 2F: Structural Fire Protection',  'Plan Approval Module 2F — Structural fire protection (RO Code App. 2 A2.2)', 60, '{}', '{}', null, '{}', 36, true),
  ('PA_2G',       'plan_approval', 'PA 2G: Safety Equipment',            'Plan Approval Module 2G — Safety equipment & COLREG (RO Code App. 2 A2.2)', 70, '{}', '{}', null, '{}', 36, true),
  ('PA_2H',       'plan_approval', 'PA 2H: Oil Pollution (Annex I)',     'Plan Approval Module 2H — Oil pollution prevention MARPOL Annex I (RO Code App. 2 A2.2)', 80, '{}', '{}', null, '{}', 36, true),
  ('PA_2I',       'plan_approval', 'PA 2I: NLS Pollution (Annex II)',    'Plan Approval Module 2I — NLS pollution prevention MARPOL Annex II (RO Code App. 2 A2.2)', 90, '{}', '{}', null, '{}', 36, true),
  ('PA_2J',       'plan_approval', 'PA 2J: Radio Installations',         'Plan Approval Module 2J — Radio installations SOLAS Ch. IV (RO Code App. 2 A2.2)', 100, '{}', '{}', null, '{}', 36, true),
  ('PA_2K',       'plan_approval', 'PA 2K: Chemical Bulk (IBC)',         'Plan Approval Module 2K — Carriage of dangerous chemicals in bulk IBC Code (RO Code App. 2 A2.2)', 110, '{}', '{}', null, '{}', 36, true),
  ('PA_2L',       'plan_approval', 'PA 2L: Liquefied Gases (IGC)',       'Plan Approval Module 2L — Carriage of liquefied gases in bulk IGC Code (RO Code App. 2 A2.2)', 120, '{}', '{}', null, '{}', 36, true),
  ('PA_CYBER',    'plan_approval', 'PA Cyber: Cyber Resilience (E26/E27)', 'Plan Approval — Whole-ship & CBS cyber resilience design appraisal (IACS UR E26 / E27)', 130, '{}', '{}', null, '{}', 36, true),

  -- Grid 6: Materials, Components & Testing (7 rows — IACS UR W / M / E / Z17)
  ('MAT_STEEL',      'materials_testing', 'Rolled Steel & Non-Ferrous',      'Plates, sections, pipes & aluminium alloys (IACS UR W11/W25)', 10, '{}', '{}', null, '{}', 36, true),
  ('MAT_CAST_FORGE', 'materials_testing', 'Castings & Forgings',             'Hull castings, stern frames, rudder stocks & shafts (IACS UR W7/W8)', 20, '{}', '{}', null, '{}', 36, true),
  ('MAT_WELD_NDT',   'materials_testing', 'Welding, Consumables & NDT',      'WPS/WPQR, welding consumables & NDT witnessing (IACS UR W17/W28/Z)', 30, '{}', '{}', null, '{}', 36, true),
  ('MAT_COMP_FRP',   'materials_testing', 'Composites (FRP/GRP) & Coatings', 'FRP/GRP laminates, PSPC coatings & non-metallics (Class / Yacht / HSC)', 40, '{}', '{}', null, '{}', 36, true),
  ('EQ_MACH_PROP',   'materials_testing', 'Machinery, Propulsion & Boilers', 'Diesel/dual-fuel engines, gearboxes, pressure vessels & valves (IACS UR M)', 50, '{}', '{}', null, '{}', 36, true),
  ('EQ_ELEC_AUTO',   'materials_testing', 'Electrical & Automation',         'Switchboards, cables, AMS/UMS, batteries & HV systems (IACS UR E)', 60, '{}', '{}', null, '{}', 36, true),
  ('EQ_CYBER_E27',   'materials_testing', 'Cyber Resilience Eq. (UR E27)',   'On-board CBS/equipment cyber hardening, FAT & Type Approval (IACS UR E27 / IEC 62443)', 65, '{}', '{}', null, '{}', 36, true),
  ('MED_LSA',        'materials_testing', 'Life-Saving Appliances (MED/1)',  'Lifeboats, liferafts, rescue boats, lifejackets, davits & pyrotechnics (EU MED/1 / LSA Code)', 70, '{}', '{}', null, '{}', 36, true),
  ('MED_ENV',        'materials_testing', 'Environmental & Pollution Eq. (MED/2)', 'OWS, ODME, sewage plants, incinerators, BWMS & EGCS/scrubbers (EU MED/2 / MARPOL / BWM / AFS)', 80, '{}', '{}', null, '{}', 36, true),
  ('MED_FFE',        'materials_testing', 'Fire Protection & FTP (MED/3)',   'A/B/H divisions, FTP materials, fixed CO2/foam/mist, extinguishers & SCBA (EU MED/3 / FSS / FTP)', 90, '{}', '{}', null, '{}', 36, true),
  ('MED_NAV_RAD',    'materials_testing', 'Navigation & Radio Eq. (MED/4–5)', 'ECDIS, radar, gyro, VDR, AIS, GMDSS, EPIRB & SART (EU MED/4–5 / SOLAS IV–V / COLREG)', 100, '{}', '{}', null, '{}', 36, true),
  ('SVC_SUPPLIER',   'materials_testing', 'Approved Service Suppliers',      'UTM, radio, LSA, FFE, diving/IWS & VDR supplier audits (IACS UR Z17)', 110, '{}', '{}', null, '{}', 36, true)
on conflict (code) do update set
  section = excluded.section,
  label = excluded.label,
  description = excluded.description,
  sort_order = excluded.sort_order,
  vessel_type_iacs_codes = excluded.vessel_type_iacs_codes,
  vessel_type_mms_codes = excluded.vessel_type_mms_codes,
  certificate_type_code = excluded.certificate_type_code,
  survey_catalog_codes = excluded.survey_catalog_codes,
  reverification_months = excluded.reverification_months,
  active = excluded.active;

-- Populate all valid cell rules by cross-joining rows x columns within each section,
-- marking the 11 IMO HSSC statutory N/A cells and 8 RO Code App. 2 plan approval ship-type N/A cells.
insert into qual.matrix_cell_rule (row_code, section, col_code, is_applicable, min_practical_count, note)
select
  r.code,
  r.section,
  c.code,
  not (
    (r.code = 'TON'   and c.code in ('ANNUAL', 'INTERMEDIATE', 'RENEWAL'))
    or (r.code = 'LL'    and c.code = 'INTERMEDIATE')
    or (r.code = 'PSS'   and c.code in ('ANNUAL', 'INTERMEDIATE'))
    or (r.code = 'SR'    and c.code = 'ANNUAL')
    or (r.code = 'ISPP'  and c.code in ('ANNUAL', 'INTERMEDIATE'))
    or (r.code = 'AFS'   and c.code in ('ANNUAL', 'INTERMEDIATE'))
    or (r.code = 'YACHT_PAX' and c.code in ('ANNUAL', 'INTERMEDIATE'))
    or (r.code = 'PA_2I' and c.code in ('CONVENTIONAL', 'PASSENGER', 'YACHT', 'OFFSHORE'))
    or (r.code = 'PA_2K' and c.code in ('CONVENTIONAL', 'BULK_OIL', 'PASSENGER', 'YACHT', 'OFFSHORE'))
    or (r.code = 'PA_2L' and c.code in ('CONVENTIONAL', 'BULK_OIL', 'PASSENGER', 'YACHT', 'OFFSHORE'))
    or (r.code = 'SVC_SUPPLIER' and c.code in ('PRODUCT_INSPECT', 'TYPE_APPROVAL'))
  ) as is_applicable,
  0,
  case
    when r.code = 'AFS' and c.code = 'RENEWAL' then 'Covers Additional / Change survey under AFS Annex 4 Reg. 1'
    when r.code = 'YACHT_PAX' and c.code in ('ANNUAL', 'INTERMEDIATE') then 'Passenger Yacht Code follows annual renewal cycle aligned with PSS'
    when r.code = 'PA_2I' and c.code in ('CONVENTIONAL', 'PASSENGER', 'YACHT', 'OFFSHORE') then 'MARPOL Annex II NLS in bulk applies to chemical/NLS tankers'
    when r.code = 'PA_2K' and c.code in ('CONVENTIONAL', 'BULK_OIL', 'PASSENGER', 'YACHT', 'OFFSHORE') then 'IBC Code applies only to chemical tankers'
    when r.code = 'PA_2L' and c.code in ('CONVENTIONAL', 'BULK_OIL', 'PASSENGER', 'YACHT', 'OFFSHORE') then 'IGC Code applies only to liquefied gas carriers'
    when r.code = 'SVC_SUPPLIER' and c.code in ('PRODUCT_INSPECT', 'TYPE_APPROVAL') then 'IACS UR Z17 covers supplier audits and approval only'
    else null
  end
from qual.matrix_row r
join qual.matrix_column c on c.section = r.section
on conflict (row_code, col_code) do update set
  section = excluded.section,
  is_applicable = excluded.is_applicable,
  note = excluded.note;


-- ---------------------------------------------------------------------------
-- ADR-0037: Class Notation Reference Seeds (Reasons, Rendering, Baseline MMS Catalogue)
-- ---------------------------------------------------------------------------

insert into core.notation_status_reason (code, applies_to, label, description, display_order) values
  ('SURVEY_OVERDUE',       'suspend',   'Required survey overdue', 'Notation-specific or class survey exceeded its due window', 10),
  ('CONDITION_OF_CLASS',   'suspend',   'Overdue Condition of Class', 'Unresolved Condition of Class affecting notation compliance', 20),
  ('EQUIPMENT_DEFECT',     'suspend',   'Equipment or system defect', 'Equipment required for the notation is inoperative or non-compliant', 30),
  ('CLASS_SUSPENDED',      'suspend',   'Vessel class suspended', 'Suspended in conjunction with vessel class suspension', 40),
  ('OWNER_REQUEST_SUSP',   'suspend',   'Owner request (temporary)', 'Temporary suspension requested by owner or manager', 50),

  ('OWNER_REQUEST_WD',     'withdraw',  'Owner request (permanent)', 'Permanent withdrawal requested by owner or manager', 10),
  ('EQUIPMENT_REMOVED',    'withdraw',  'Equipment permanently removed', 'Required system or arrangement removed from vessel', 20),
  ('NON_COMPLIANCE_PERM',  'withdraw',  'Permanent non-compliance', 'Vessel no longer meets rule requirements for the notation', 30),
  ('TRANSFER_OUT',         'withdraw',  'Transfer of Class out', 'Vessel transferred out of society class', 40),
  ('SCRAPPED_DECOMM',      'withdraw',  'Vessel decommissioned / scrapped', 'Vessel removed from service', 50),

  ('SURVEY_COMPLETED',     'reinstate', 'Required survey completed satisfactorily', 'Verification survey completed and found in order', 10),
  ('DEFECT_RECTIFIED',     'reinstate', 'Defect or Condition of Class cleared', 'Non-compliance rectified and verified by surveyor', 20),
  ('CLASS_REINSTATED',     'reinstate', 'Vessel class reinstated', 'Reinstated following vessel class reinstatement', 30),

  ('REQUEST_WITHDRAWN',    'cancel',    'Request withdrawn by applicant', 'Owner or surveyor withdrew notation request before assignment', 10),
  ('ENTERED_IN_ERROR',     'cancel',    'Entered in error', 'Duplicate or erroneous notation request', 20),
  ('NOT_APPLICABLE',       'cancel',    'Not applicable to vessel', 'Vessel design or equipment does not qualify', 30),

  ('TECHNICAL_UPDATE',     'amend',     'Technical parameter update', 'Parameter updated following approved modification or re-measurement', 10),
  ('CORRECTION',           'amend',     'Clerical correction', 'Correction of previously entered parameter value', 20),

  ('SUPERSEDED_BY_RULE',   'supersede', 'Superseded by updated class rules', 'Replaced by newer notation under revised rule edition', 10),
  ('UPGRADE_CONVERSION',   'supersede', 'Notation upgrade / conversion', 'Vessel upgraded or converted to a higher/different notation', 20)
on conflict (code) do update
  set applies_to = excluded.applies_to,
      label = excluded.label,
      description = excluded.description,
      display_order = excluded.display_order,
      is_active = true;

-- Class notation rendering rules, notations, parameters, ship-type links, compatibility rules, and survey requirements are seeded in 012_class_notations.sql
-- ---------------------------------------------------------------------------
-- ADR-0038: Ship Breakdown Controlled Vocabularies & Reference Templates
-- ---------------------------------------------------------------------------

insert into core.breakdown_node_kind (code, label, description, sort_order, is_active) values
  ('group',      'Group',      'Top-level SFI-style functional group (e.g. Hull, Machinery, Electrical)', 10, true),
  ('system',     'System',     'Functional shipboard system or subsystem',                                 20, true),
  ('space',      'Space',      'Structural hull compartment, cargo hold, ballast tank, or void space',     30, true),
  ('equipment',  'Equipment',  'Surveyable machinery, boiler, crane, pump, or safety equipment item',      40, true),
  ('component',  'Component',  'Sub-assembly or replaceable component (e.g. turbocharger, shaft)',         50, true)
on conflict (code) do update
  set label = excluded.label,
      description = excluded.description,
      sort_order = excluded.sort_order,
      is_active = excluded.is_active;

insert into core.space_type (code, label, is_ballast, esp_relevant, sort_order, is_active) values
  ('cargo_hold',        'Cargo Hold',                 false, true,  10, true),
  ('cargo_tank',        'Cargo Tank',                 false, true,  20, true),
  ('water_ballast_tank','Water Ballast Tank',         true,  true,  30, true),
  ('double_bottom_wb',  'Double Bottom Ballast Tank', true,  true,  40, true),
  ('topside_wb',        'Topside Ballast Tank',       true,  true,  50, true),
  ('fore_peak_wb',      'Fore Peak Ballast Tank',     true,  true,  60, true),
  ('aft_peak_wb',       'Aft Peak Ballast Tank',      true,  true,  70, true),
  ('fuel_oil_tank',     'Fuel Oil Tank',              false, false, 80, true),
  ('fresh_water_tank',  'Fresh Water Tank',           false, false, 90, true),
  ('void_space',        'Void Space / Cofferdam',     false, true,  100, true),
  ('machinery_space',   'Machinery Space',            false, false, 110, true)
on conflict (code) do update
  set label = excluded.label,
      is_ballast = excluded.is_ballast,
      esp_relevant = excluded.esp_relevant,
      sort_order = excluded.sort_order,
      is_active = excluded.is_active;

insert into core.equipment_type (code, label, category, cms_eligible, sort_order, is_active) values
  ('main_engine',         'Main Propulsion Engine',       'propulsion',    true,  10, true),
  ('aux_generator',       'Auxiliary Diesel Generator',   'power',         true,  20, true),
  ('boiler',              'Auxiliary / Exhaust Boiler',   'machinery',     false, 30, true),
  ('steering_gear',       'Steering Gear',                'propulsion',    true,  40, true),
  ('shafting_propeller',  'Shafting & Propeller',         'propulsion',    true,  50, true),
  ('main_switchboard',    'Main Switchboard',             'electrical',    false, 60, true),
  ('emergency_generator', 'Emergency Generator',          'electrical',    false, 70, true),
  ('fire_pump',           'Fire / Emergency Fire Pump',   'safety',        false, 80, true),
  ('inert_gas_system',    'Inert Gas System',             'cargo',         false, 90, true),
  ('cargo_pump',          'Cargo Pump',                   'cargo',         true,  100, true),
  ('cargo_gear',          'Cargo Crane / Lifting Gear',   'cargo',         false, 110, true),
  ('lsa_system',          'Life-Saving Appliances',       'safety',        false, 120, true),
  ('bwts',                'Ballast Water Treatment',      'environmental', false, 130, true),
  ('scrubber',            'Exhaust Gas Cleaning System',  'environmental', false, 140, true)
on conflict (code) do update
  set label = excluded.label,
      category = excluded.category,
      cms_eligible = excluded.cms_eligible,
      sort_order = excluded.sort_order,
      is_active = excluded.is_active;

insert into core.breakdown_change_reason (code, label, description, requires_reference, sort_order, is_active) values
  ('initial_setup',         'Initial Setup',         'Initial breakdown instantiation from published template', false, 10, true),
  ('sister_ship_clone',     'Sister-Ship Clone',     'Cloned breakdown structure from a sister vessel',         false, 20, true),
  ('retrofit_addition',     'Retrofit / Addition',   'New equipment or space fitted during service or drydock', true,  30, true),
  ('equipment_replacement', 'Equipment Replacement', 'In-kind or upgraded replacement of surveyable equipment', true,  40, true),
  ('decommissioned',        'Decommissioned',        'Equipment permanently removed or isolated from service',  true,  50, true),
  ('conversion',            'Vessel Conversion',     'Major structural or functional conversion',               true,  60, true),
  ('template_upgrade',      'Template Upgrade',      'Additive synchronization from newer template version',    false, 70, true),
  ('survey_inspection',     'Survey Inspection',     'Condition assessment or verification during survey',      false, 80, true),
  ('data_correction',       'Data Correction',       'Correction of technical particulars or classification',   false, 90, true)
on conflict (code) do update
  set label = excluded.label,
      description = excluded.description,
      requires_reference = excluded.requires_reference,
      sort_order = excluded.sort_order,
      is_active = excluded.is_active;

-- Seed two published reference templates (Bulk Carrier & Oil Tanker) idempotently.
do $$
declare
  v_bc_id integer;
  v_ot_id integer;
  v_hull integer;
  v_mach integer;
  v_elec integer;
  v_safe integer;
  v_me integer;
  v_dg integer;
  v_ch integer;
  v_wb integer;
  v_ct integer;
  v_cms_cat integer;
begin
  select id into v_cms_cat from core.survey_audit_catalog where code = 'CL-R' limit 1;

  -- 1) Bulk Carrier Template (BC-STD v1.0)
  select id into v_bc_id from core.breakdown_template where code = 'BC-STD' and version = '1.0';
  if v_bc_id is null then
    insert into core.breakdown_template (code, name, description, version, status, is_active)
    values ('BC-STD', 'Bulk Carrier Standard Breakdown', 'Standard SFI-aligned hull, cargo hold, ballast tank, and machinery breakdown for Bulk Carriers.', '1.0', 'draft', true)
    returning id into v_bc_id;

    insert into core.breakdown_template_ship_type (template_id, vessel_type_mms)
    values (v_bc_id, 'BC') on conflict do nothing;

    insert into core.breakdown_template_node (template_id, code, name, node_kind, sort_order, is_mandatory)
    values (v_bc_id, 'HULL', 'Hull & Spaces', 'group', 10, true) returning id into v_hull;
    insert into core.breakdown_template_node (template_id, code, name, node_kind, sort_order, is_mandatory)
    values (v_bc_id, 'MACH', 'Machinery & Propulsion', 'group', 20, true) returning id into v_mach;
    insert into core.breakdown_template_node (template_id, code, name, node_kind, sort_order, is_mandatory)
    values (v_bc_id, 'ELEC', 'Electrical & Automation', 'group', 30, true) returning id into v_elec;
    insert into core.breakdown_template_node (template_id, code, name, node_kind, sort_order, is_mandatory)
    values (v_bc_id, 'SAFE', 'Safety & Navigation', 'group', 40, true) returning id into v_safe;

    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, space_type, instance_code_pattern, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_bc_id, v_hull, 'CH', 'Cargo Hold', 'space', 'cargo_hold', 'CH-{n}', 10, true, 5, true, true) returning id into v_ch;
    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, space_type, instance_code_pattern, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_bc_id, v_hull, 'WBT', 'Water Ballast Tank', 'space', 'water_ballast_tank', 'WBT-{n}', 20, true, 4, true, true) returning id into v_wb;
    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, space_type, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_bc_id, v_hull, 'FP-WBT', 'Fore Peak Ballast Tank', 'space', 'fore_peak_wb', 30, false, 1, true, true);

    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, equipment_type, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_bc_id, v_mach, 'ME', 'Main Propulsion Engine', 'equipment', 'main_engine', 10, false, 1, true, true) returning id into v_me;
    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, equipment_type, instance_code_pattern, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_bc_id, v_mach, 'DG', 'Auxiliary Diesel Generator', 'equipment', 'aux_generator', 'DG-{n}', 20, true, 3, true, true) returning id into v_dg;
    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, equipment_type, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_bc_id, v_mach, 'SG', 'Steering Gear', 'equipment', 'steering_gear', 30, false, 1, true, true);
    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, equipment_type, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_bc_id, v_elec, 'MSB', 'Main Switchboard', 'equipment', 'main_switchboard', 10, false, 1, true, true);
    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, equipment_type, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_bc_id, v_safe, 'LSA', 'Life-Saving Appliances', 'system', 'lsa_system', 10, false, 1, true, true);

    insert into core.breakdown_template_node_particular (template_node_id, attr_key, attr_title, data_type, unit, is_required, is_internal, sort_order) values
      (v_me, 'maker', 'Manufacturer', 'text', null, true, false, 10),
      (v_me, 'model', 'Model / Type', 'text', null, true, false, 20),
      (v_me, 'mcr_kw', 'MCR Output', 'decimal', 'kW', true, false, 30),
      (v_me, 'serial_no', 'Serial Number', 'text', null, false, false, 40),
      (v_me, 'surveyor_note', 'Internal Surveyor Note', 'text', null, false, true, 50),
      (v_dg, 'maker', 'Manufacturer', 'text', null, false, false, 10),
      (v_dg, 'rated_kw', 'Rated Power', 'decimal', 'kW', false, false, 20),
      (v_dg, 'serial_no', 'Serial Number', 'text', null, false, false, 30),
      (v_ch, 'capacity_m3', 'Grain Capacity', 'decimal', 'm3', false, false, 10),
      (v_wb, 'capacity_m3', 'Tank Capacity', 'decimal', 'm3', false, false, 10);

    if v_cms_cat is not null then
      insert into core.breakdown_template_node_survey_item (template_node_id, survey_catalog_id, scheme, interval_months) values
        (v_me, v_cms_cat, 'CMS', 60),
        (v_dg, v_cms_cat, 'CMS', 60)
      on conflict do nothing;
    end if;

    update core.breakdown_template set status = 'published', published_at = now() where id = v_bc_id;
  end if;

  -- 2) Oil Tanker Template (OT-STD v1.0)
  select id into v_ot_id from core.breakdown_template where code = 'OT-STD' and version = '1.0';
  if v_ot_id is null then
    insert into core.breakdown_template (code, name, description, version, status, is_active)
    values ('OT-STD', 'Oil Tanker Standard Breakdown', 'Standard hull, cargo tank, ballast tank, and machinery breakdown for Oil Tankers.', '1.0', 'draft', true)
    returning id into v_ot_id;

    insert into core.breakdown_template_ship_type (template_id, vessel_type_mms)
    values (v_ot_id, 'OT') on conflict do nothing;

    insert into core.breakdown_template_node (template_id, code, name, node_kind, sort_order, is_mandatory)
    values (v_ot_id, 'HULL', 'Hull & Cargo Tanks', 'group', 10, true) returning id into v_hull;
    insert into core.breakdown_template_node (template_id, code, name, node_kind, sort_order, is_mandatory)
    values (v_ot_id, 'MACH', 'Machinery & Propulsion', 'group', 20, true) returning id into v_mach;

    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, space_type, instance_code_pattern, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_ot_id, v_hull, 'COT', 'Cargo Oil Tank', 'space', 'cargo_tank', 'COT-{n}', 10, true, 6, true, true) returning id into v_ct;
    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, space_type, instance_code_pattern, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_ot_id, v_hull, 'WBT', 'Water Ballast Tank', 'space', 'water_ballast_tank', 'WBT-{n}', 20, true, 6, true, true);
    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, equipment_type, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_ot_id, v_mach, 'ME', 'Main Propulsion Engine', 'equipment', 'main_engine', 10, false, 1, true, true) returning id into v_me;
    insert into core.breakdown_template_node (template_id, parent_node_id, code, name, node_kind, equipment_type, sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf)
    values (v_ot_id, v_mach, 'IGS', 'Inert Gas System', 'system', 'inert_gas_system', 20, false, 1, true, true);

    insert into core.breakdown_template_node_particular (template_node_id, attr_key, attr_title, data_type, unit, is_required, is_internal, sort_order) values
      (v_ct, 'capacity_m3', 'Tank Capacity', 'decimal', 'm3', false, false, 10),
      (v_me, 'maker', 'Manufacturer', 'text', null, true, false, 10),
      (v_me, 'mcr_kw', 'MCR Output', 'decimal', 'kW', true, false, 20);

    if v_cms_cat is not null then
      insert into core.breakdown_template_node_survey_item (template_node_id, survey_catalog_id, scheme, interval_months) values
        (v_me, v_cms_cat, 'CMS', 60)
      on conflict do nothing;
    end if;

    update core.breakdown_template set status = 'published', published_at = now() where id = v_ot_id;
  end if;
end $$;


-- ADR-0039: Seed survey report workflow types, document requirements, amendment reasons, and starter checklist template.
insert into core.report_workflow_type (
  code, name, job_type, countersign_policy, review_policy,
  release_action_code, countersign_action_code, submit_deadline_days, requires_attendance, is_active
) values
  ('class_periodical', 'Class Periodical Survey Report', 'survey', 'if_lead_lacks_release', 'mandatory', 'survey.report.release', 'survey.report.countersign', 14, true, true),
  ('statutory', 'Statutory Survey Report', 'survey', 'if_lead_lacks_release', 'mandatory', 'survey.report.release', 'survey.report.countersign', 14, true, true),
  ('occasional_damage', 'Occasional / Damage Survey Report', 'survey', 'if_lead_lacks_release', 'mandatory', 'survey.report.release', 'survey.report.countersign', 7, true, true),
  ('audit', 'Management System Audit Report (ISM/ISPS/MLC)', 'audit', 'never', 'mandatory', 'audit_trail.report.release', null, 14, true, true),
  ('newbuilding_progress', 'Newbuilding Progress Survey Report', 'newbuilding', 'if_lead_lacks_release', 'optional', 'survey.report.release', 'survey.report.countersign', 14, true, true),
  ('mc_testing', 'Materials & Components Testing Report', 'mc_testing', 'if_lead_lacks_release', 'mandatory', 'survey.report.release', 'survey.report.countersign', 10, true, true)
on conflict (code) do update
  set name = excluded.name,
      job_type = excluded.job_type,
      countersign_policy = excluded.countersign_policy,
      review_policy = excluded.review_policy,
      release_action_code = excluded.release_action_code,
      countersign_action_code = excluded.countersign_action_code,
      submit_deadline_days = excluded.submit_deadline_days,
      requires_attendance = excluded.requires_attendance,
      is_active = excluded.is_active;

insert into core.report_amendment_reason (code, name, is_active) values
  ('clerical_error', 'Clerical or typographical correction', true),
  ('technical_correction', 'Technical finding or calculation correction', true),
  ('late_information', 'Late-arriving test, gauging, or owner documentation', true),
  ('reviewer_post_release_finding', 'Post-release technical review or audit finding', true),
  ('client_request', 'Verified owner or flag administration request', true)
on conflict (code) do update
  set name = excluded.name,
      is_active = excluded.is_active;

-- Conditional document requirements (ESP Thickness Measurement Report for Bulk Carriers / Oil Tankers at Special/Intermediate)
insert into core.report_document_requirement (workflow_type_code, doc_type, vessel_type_mms, survey_audit_type_code, description, is_active)
select v.wf, v.dt, v.vt, v.sat, v.descr, true
from (values
  ('class_periodical', 'esp_thickness_measurement', 'BC', 'SS', 'ESP Thickness Measurement Report (Bulk Carrier Special Survey)'),
  ('class_periodical', 'esp_thickness_measurement', 'BC', 'IS', 'ESP Thickness Measurement Report (Bulk Carrier Intermediate Survey)'),
  ('class_periodical', 'esp_thickness_measurement', 'OT', 'SS', 'ESP Thickness Measurement Report (Oil Tanker Special Survey)'),
  ('class_periodical', 'esp_thickness_measurement', 'OT', 'IS', 'ESP Thickness Measurement Report (Oil Tanker Intermediate Survey)')
) as v(wf, dt, vt, sat, descr)
where exists (select 1 from core.report_workflow_type w where w.code = v.wf)
  and (v.vt is null or exists (select 1 from core.vessel_type_mms m where m.code = v.vt))
  and (v.sat is null or exists (select 1 from core.survey_audit_type t where t.code = v.sat))
  and not exists (
    select 1 from core.report_document_requirement r
     where r.workflow_type_code = v.wf
       and r.doc_type = v.dt
       and r.vessel_type_mms is not distinct from v.vt
       and r.survey_audit_type_code is not distinct from v.sat
  );

-- ADR-0040: Standard occasional / non-periodical survey catalog entries
insert into core.survey_audit_catalog (
  code, name, description, item_kind, is_statutory, is_mandatory, is_periodical
) values
  ('OCC-COF',   'Change of Flag Survey', 'Occasional survey for transfer of vessel to a receiving Flag Administration', 'survey', true, false, false),
  ('OCC-TOCA',  'Transfer of Class (TOCA) Survey', 'IACS PR1A / PR1C / PR1D class admission or transfer of class survey', 'survey', false, false, false),
  ('OCC-DMG',   'Damage / Repair Survey', 'Occasional survey for hull, machinery, or equipment damage and repair verification', 'survey', false, false, false),
  ('OCC-LAYUP', 'Lay-up Survey', 'Occasional survey for vessel lay-up preservation and certification', 'survey', false, false, false),
  ('OCC-REACT', 'Reactivation Survey', 'Occasional survey for vessel reactivation from lay-up', 'survey', false, false, false)
on conflict (code) do update set
  name = excluded.name,
  description = excluded.description,
  is_statutory = excluded.is_statutory,
  is_periodical = excluded.is_periodical;

-- Seed starter published checklist templates with immutable template versions & breakdown-linked items
do $$
declare
  v_cat_id integer;
  v_cof_cat_id integer;
  v_ver_id uuid;
  v_sec_hull integer;
  v_sec_mach integer;
  v_sec_cof_base integer;
  v_sec_cof_flag integer;
  v_ext_cat_id integer;
  v_sec_ext_hull integer;
  v_sec_ext_mach integer;
  v_sec_ext_pr1c integer;
  v_item_id integer;
begin
  select id into v_cat_id from core.survey_audit_catalog where code = 'CL-A' and is_active is true limit 1;
  if v_cat_id is not null and not exists (select 1 from core.checklist_template where code = 'CLS-AS-01') then
    insert into core.checklist_template (code, survey_catalog_id, workflow_type_code, name, version, status, description)
    values ('CLS-AS-01', v_cat_id, 'class_periodical', 'Class Annual Survey Checklist Template', '1.0', 'draft', 'Standard hull & machinery annual survey checklist template');

    insert into core.checklist_template_version (
      checklist_template_code, version_number, status, effective_from, change_summary
    ) values (
      'CLS-AS-01', 1, 'draft', current_date, 'Initial seeded version'
    ) returning id into v_ver_id;

    insert into core.checklist_section (template_version_id, code, section_number, title, description, sort_order)
    values (v_ver_id, 'HULL', '1', 'Hull Structure & Cargo Spaces', 'General hull, decks, hatch covers, and cargo spaces', 10)
    returning id into v_sec_hull;

    insert into core.checklist_section (template_version_id, code, section_number, title, description, sort_order)
    values (v_ver_id, 'MACH', '2', 'Machinery & Propulsion', 'Main propulsion, auxiliary machinery, and safety alarms', 20)
    returning id into v_sec_mach;

    insert into core.checklist_item (section_id, code, item_number, content, reg_reference, is_mandatory, sort_order)
    values (v_sec_hull, 'HULL-01', 1, 'Weather deck plating, coamings, and hatch cover weathertightness examined', 'IACS UR Z7 §2.1', true, 10);

    insert into core.checklist_item (section_id, code, item_number, content, target_space_type, reg_reference, is_mandatory, sort_order)
    values (v_sec_hull, 'HULL-HOLD-01', 2, 'Cargo hold internal structure, bilge wells, and coating condition examined', 'cargo_hold', 'IACS UR Z10.2', true, 20)
    returning id into v_item_id;

    insert into core.checklist_item_particular (checklist_item_id, attr_key, attr_title, data_type, unit, selection_options, is_required, sort_order)
    values (v_item_id, 'coating_condition', 'Coating Condition', 'selection', null, '["Good","Fair","Poor"]'::jsonb, false, 10);

    insert into core.checklist_item (section_id, code, item_number, content, target_equipment_type, reg_reference, is_mandatory, sort_order)
    values (v_sec_mach, 'MACH-ME-01', 1, 'Main propulsion engine general examination, safety devices, and operational test', 'main_engine', 'IACS UR Z7 §3.1', true, 10)
    returning id into v_item_id;

    insert into core.checklist_item_particular (checklist_item_id, attr_key, attr_title, data_type, unit, min_value, max_value, is_required, sort_order)
    values (v_item_id, 'running_hours', 'Running Hours at Survey', 'integer', 'hrs', 0, 500000, false, 10);
  end if;

  -- Starter Change of Flag occasional survey template (demonstrating Tier 1 + flag_code layering)
  select id into v_cof_cat_id from core.survey_audit_catalog where code = 'OCC-COF' limit 1;
  if v_cof_cat_id is not null and not exists (select 1 from core.checklist_template where code = 'OCC-COF-01') then
    insert into core.checklist_template (code, survey_catalog_id, workflow_type_code, name, version, status, description)
    values ('OCC-COF-01', v_cof_cat_id, 'occasional_damage', 'Change of Flag Survey Checklist', '1.0', 'draft', 'Standard Change of Flag survey checklist with receiving-flag national requirements');

    insert into core.checklist_template_version (
      checklist_template_code, version_number, status, effective_from, change_summary
    ) values (
      'OCC-COF-01', 1, 'draft', current_date, 'Initial Change of Flag checklist'
    ) returning id into v_ver_id;

    insert into core.checklist_section (template_version_id, code, section_number, title, description, sort_order)
    values (v_ver_id, 'COF-GEN', '1', 'General Change of Flag Verification', 'Carving & marking, radio reprogramming, statutory certificates, and safety markings', 10)
    returning id into v_sec_cof_base;

    insert into core.checklist_section (template_version_id, code, section_number, title, description, sort_order)
    values (v_ver_id, 'COF-FLAG', '2', 'Receiving Flag National Requirements', 'Flag-specific requirements filtered by receiving flag_code', 20)
    returning id into v_sec_cof_flag;

    insert into core.checklist_item (section_id, code, item_number, content, reg_reference, is_mandatory, sort_order)
    values
      (v_sec_cof_base, 'COF-01', 1, 'Vessel name, port of registry, IMO number, and draft/load line markings verified against new Flag registration', 'SOLAS XI-1/3', true, 10),
      (v_sec_cof_base, 'COF-02', 2, 'EPIRB, AIS, VHF/MF-HF DSC, and SSAS reprogrammed with new MMSI / Call Sign and LRIT conformance test verified', 'SOLAS IV / V', true, 20),
      (v_sec_cof_base, 'COF-03', 3, 'Existing statutory certificates verified and re-issued under receiving Flag Administration authorization', 'IACS PR28', true, 30);

    insert into core.checklist_item (section_id, code, item_number, content, reg_reference, is_mandatory, sort_order)
    values (v_sec_cof_flag, 'COF-PA-01', 1, 'Panama Maritime Authority (PMA) medical chest, flag circulars, and crew endorsement compliance verified', 'PMA MMC-133', true, 10)
    returning id into v_item_id;

    insert into core.checklist_item_condition (checklist_item_id, condition_type, condition_operator, condition_value, condition_group)
    values (v_item_id, 'flag_code', 'eq', 'PA', 1);
  end if;

  -- ADR-0041: IACS PR1C 3-month Class Renewal Extension Annual-Scope Survey (additive over CLS-AS-01)
  select id into v_ext_cat_id from core.survey_audit_catalog where code = 'CL-EXT-A' and is_active is true limit 1;
  if v_ext_cat_id is not null and not exists (select 1 from core.checklist_template where code = 'CLS-EXT-A') then
    insert into core.checklist_template (code, survey_catalog_id, workflow_type_code, name, version, status, description)
    values (
      'CLS-EXT-A',
      v_ext_cat_id,
      'class_periodical',
      'Class Renewal Extension (IACS PR1C) Annual-Scope Checklist',
      '1.0',
      'draft',
      'Additive IACS PR1C 3-month Class renewal postponement checklist inheriting CLS-AS-01 Annual Hull & Machinery sections plus PR1C extension verification items'
    );

    insert into core.checklist_template_version (
      checklist_template_code, version_number, status, effective_from, change_summary
    ) values (
      'CLS-EXT-A', 1, 'draft', current_date, 'Initial seeded IACS PR1C additive checklist'
    ) returning id into v_ver_id;

    insert into core.checklist_section (template_version_id, code, section_number, title, description, sort_order)
    values (v_ver_id, 'EXT-HULL', '1', 'Hull Structure & Cargo Spaces (Annual Scope)', 'Inherited from CLS-AS-01 HULL section per IACS PR1C', 10)
    returning id into v_sec_ext_hull;

    insert into core.checklist_section_include (section_id, include_template_code, include_section_code, exclude_item_codes, sort_order)
    values (v_sec_ext_hull, 'CLS-AS-01', 'HULL', '{}'::text[], 10);

    insert into core.checklist_section (template_version_id, code, section_number, title, description, sort_order)
    values (v_ver_id, 'EXT-MACH', '2', 'Machinery & Propulsion (Annual Scope)', 'Inherited from CLS-AS-01 MACH section per IACS PR1C', 20)
    returning id into v_sec_ext_mach;

    insert into core.checklist_section_include (section_id, include_template_code, include_section_code, exclude_item_codes, sort_order)
    values (v_sec_ext_mach, 'CLS-AS-01', 'MACH', '{}'::text[], 10);

    insert into core.checklist_section (template_version_id, code, section_number, title, description, sort_order)
    values (v_ver_id, 'PR1C-EXT', '3', 'IACS PR1C Renewal Extension Verification', 'Additional verification items specific to 3-month Class renewal postponement under exceptional circumstances', 30)
    returning id into v_sec_ext_pr1c;

    insert into core.checklist_item (section_id, code, item_number, content, reg_reference, is_mandatory, sort_order)
    values
      (v_sec_ext_pr1c, 'PR1C-01', 1, 'Headquarters / Flag Administration written authorization for up to 3-month Class renewal postponement under exceptional circumstances verified', 'IACS PR1C / UR Z7', true, 10),
      (v_sec_ext_pr1c, 'PR1C-02', 2, 'Class status reviewed confirming no overdue Conditions of Class (CoCs), statutory deficiencies, or outstanding continuous survey items', 'IACS PR1C', true, 20),
      (v_sec_ext_pr1c, 'PR1C-03', 3, 'Vessel confirmed fit to proceed for the extended validity period (<= 3 months) pending completion of full Special/Renewal Survey', 'IACS PR1C', true, 30);
  end if;

  -- Ensure previously seeded untouched starter templates are also in 'draft' status
  update core.checklist_template_version v
     set status = 'draft',
         published_at = null
   where v.checklist_template_code in ('CLS-AS-01', 'OCC-COF-01')
     and v.version_number = 1
     and v.status = 'published'
     and v.published_by is null
     and not exists (
       select 1 from core.checklist_template_version d
        where d.checklist_template_code = v.checklist_template_code
          and d.status = 'draft'
     )
     and not exists (
       select 1 from survey.job_checklist jc
        where jc.template_version_id = v.id
     );

  update core.checklist_template t
     set status = 'draft'
   where t.code in ('CLS-AS-01', 'OCC-COF-01')
     and t.status = 'published'
     and not exists (
       select 1 from core.checklist_template_version v
        where v.checklist_template_code = t.code
          and v.status = 'published'
     );
end $$;

insert into audit_trail.event_type (code, description, regulated, reason_required, retention_class) values
  ('survey.report.onboard_approved', 'Survey report Stage 1 onboard approval granted and official Onboard Survey Statement issued', true, true, 'RC-2'),
  ('survey.statement.acknowledged', 'Onboard Survey Statement acknowledged by vessel Master or representative', true, false, 'RC-2'),
  ('survey.statement.revised', 'Revised Onboard Survey Statement issued prior to Head Office release, superseding prior statement', true, true, 'RC-2'),
  ('survey.report.submitted', 'Survey report revision submitted for countersign or review', true, true, 'RC-2'),
  ('survey.report.countersigned', 'Survey report revision countersigned', true, false, 'RC-2'),
  ('survey.report.countersign_returned', 'Survey report revision returned by countersigner', true, false, 'RC-2'),
  ('survey.report.review_approved', 'Survey report revision approved by technical reviewer', true, true, 'RC-2'),
  ('survey.report.revision_requested', 'Survey report revision returned for rework', true, true, 'RC-2'),
  ('survey.report.rejected', 'Survey report revision rejected by technical reviewer', true, true, 'RC-2'),
  ('survey.report.released', 'Survey report revision officially released and posted to register', true, true, 'RC-2'),
  ('survey.report.amendment_opened', 'Amendment revision opened for released survey report', true, true, 'RC-2'),
  ('party.organization.portal_visibility_updated', 'Organization client portal visible ship_party roles updated', true, false, 'RC-3'),
  ('iam.privileged_change.proposed', 'Four-eyes privileged change proposed', true, true, 'RC-1'),
  ('iam.privileged_change.approved', 'Four-eyes privileged change approved and executed', true, true, 'RC-1'),
  ('iam.privileged_change.rejected', 'Four-eyes privileged change rejected', true, true, 'RC-1'),
  ('iam.privileged_change.cancelled', 'Four-eyes privileged change cancelled by proposer', true, false, 'RC-2'),
  ('survey.job.competence_bypass_revoked', 'Survey job manual competence bypass revoked', true, true, 'RC-2'),
  ('survey.certificate.superseded', 'Onboard-locked certificate line superseded with replacement before release', true, true, 'RC-2'),
  ('fleet.survey_audit.credited', 'Fleet survey or audit schedule credited from released report', true, false, 'RC-2'),
  ('fleet.survey_audit.postponed', 'Fleet survey or audit schedule postponed from released report', true, false, 'RC-2'),
  ('fleet.certificate.issued', 'Fleet certificate issued from released report', true, false, 'RC-2'),
  ('fleet.certificate.updated', 'Fleet certificate endorsed, extended, or withdrawn from released report', true, false, 'RC-2')
on conflict (code) do nothing;

-- HSSC Survey Guidelines baseline (IMO Resolution A.1207(34), effective 1 Jan 2026)
-- and obligation_kind classification for private.survey_window(...).
update core.survey_audit_catalog
   set hssc_resolution = case when is_statutory is true and item_kind = 'survey' then 'A.1207(34)' else hssc_resolution end,
       obligation_kind = coalesce(
         obligation_kind,
         case
           when survey_audit_type_code in ('T', 'T1', 'T2', 'T3', 'T4', 'T5', 'T6') then 'tailshaft'
           when survey_audit_type_code in ('Bo', 'Bo1', 'Bo2', 'Bo3', 'Bo4', 'Bo5', 'Bo6') then 'boiler'
           when survey_audit_type_code in ('B', 'W', 'BOT') then 'bottom'
           when item_kind = 'audit' and survey_audit_type_code = 'I' then 'audit_initial'
           when item_kind = 'audit' and survey_audit_type_code in ('In', 'P') then 'audit_intermediate'
           when item_kind = 'audit' and survey_audit_type_code = 'R' then 'audit_renewal'
           when survey_audit_type_code = 'A' then 'annual'
           when survey_audit_type_code = 'In' then 'intermediate'
           when survey_audit_type_code = 'P' then 'periodical'
           when survey_audit_type_code = 'R' then 'renewal'
           else 'other'
         end
       ),
       window_rule = coalesce(
         window_rule,
         case
           when survey_audit_type_code in ('T', 'T1', 'T2', 'T3', 'T4', 'T5', 'T6') then 'interval_from_last'
           when survey_audit_type_code in ('Bo', 'Bo1', 'Bo2', 'Bo3', 'Bo4', 'Bo5', 'Bo6') then 'interval_from_last'
           when survey_audit_type_code in ('B', 'W', 'BOT') then 'bottom_36m'
           when item_kind = 'audit' and survey_audit_type_code in ('In', 'P') then 'audit_2nd_3rd'
           when item_kind = 'audit' and survey_audit_type_code = 'R' then 'renewal_3m'
           when survey_audit_type_code = 'A' then 'each_anniversary'
           when survey_audit_type_code = 'In' then 'second_or_third_anniversary'
           when survey_audit_type_code = 'P' and period = interval '1 year' then 'each_anniversary'
           when survey_audit_type_code = 'P' then 'second_or_third_anniversary'
           when survey_audit_type_code = 'R' then 'renewal_3m'
           else 'interval_from_last'
         end
       );


-- =============================================================================
-- ADR-0041: Flag Delegation 3-Grid Authorization Matrix Reference Catalogs
-- (Catalog codes ONLY — zero default real Flag Administration permissions.)
-- =============================================================================

insert into core.certificate_document_outcome
  (code, name, description, is_statutory_certificate, creates_vessel_certificate)
values
  ('CONVENTION_CERT', 'Convention Certificate', 'Formal statutory certificate issued under an applicable international convention.', true, true),
  ('SOC', 'Statement of Compliance', 'Voluntary or non-party Statement of Compliance issued against convention technical requirements.', false, true),
  ('NATIONAL_CERT', 'National Certificate', 'Flag-specific national statutory certificate.', true, true),
  ('EXEMPTION_CERT', 'Exemption Certificate', 'Statutory exemption certificate issued under Flag Administration authorization.', true, true),
  ('SURVEY_RECOMMENDATION', 'Survey Report / Recommendation to Administration', 'Survey completion and technical recommendation transmitted to the Flag Administration for external issuance.', false, false)
on conflict (code) do update
  set name = excluded.name,
      description = excluded.description,
      is_statutory_certificate = excluded.is_statutory_certificate,
      creates_vessel_certificate = excluded.creates_vessel_certificate;

insert into core.maritime_convention (code, name, short_name, imo_instrument)
values
  ('SOLAS', 'International Convention for the Safety of Life at Sea, 1974', 'SOLAS 1974', 'SOLAS 1974'),
  ('SOLAS_PROT_78', 'Protocol of 1978 relating to the International Convention for the Safety of Life at Sea, 1974', 'SOLAS Protocol 78', 'SOLAS Protocol 1978'),
  ('SOLAS_PROT_88', 'Protocol of 1988 relating to the International Convention for the Safety of Life at Sea, 1974 (HSSC)', 'SOLAS Protocol 88', 'SOLAS Protocol 1988'),
  ('MARPOL_I', 'MARPOL Annex I — Prevention of Pollution by Oil', 'MARPOL Annex I', 'MARPOL 73/78 Annex I'),
  ('MARPOL_II', 'MARPOL Annex II — Noxious Liquid Substances in Bulk', 'MARPOL Annex II', 'MARPOL 73/78 Annex II'),
  ('MARPOL_IV', 'MARPOL Annex IV — Sewage from Ships', 'MARPOL Annex IV', 'MARPOL 73/78 Annex IV'),
  ('MARPOL_V', 'MARPOL Annex V — Garbage from Ships', 'MARPOL Annex V', 'MARPOL 73/78 Annex V'),
  ('MARPOL_VI', 'MARPOL Annex VI — Air Pollution from Ships', 'MARPOL Annex VI', 'MARPOL 73/78 Annex VI'),
  ('LOAD_LINES', 'International Convention on Load Lines, 1966', 'ILLC 1966', 'LL 1966'),
  ('LL_PROT_88', 'Protocol of 1988 relating to the International Convention on Load Lines, 1966 (HSSC)', 'LL Protocol 88', 'LL Protocol 1988'),
  ('TONNAGE_69', 'International Convention on Tonnage Measurement of Ships, 1969', 'ITC 1969', 'TONNAGE 1969'),
  ('COLREG_72', 'Convention on the International Regulations for Preventing Collisions at Sea, 1972', 'COLREG 1972', 'COLREG 1972'),
  ('AFS', 'International Convention on the Control of Harmful Anti-fouling Systems on Ships, 2001', 'AFS 2001', 'AFS 2001'),
  ('BWM', 'International Convention for the Control and Management of Ships'' Ballast Water and Sediments, 2004', 'BWM 2004', 'BWM 2004'),
  ('ISM', 'International Management Code for the Safe Operation of Ships and for Pollution Prevention', 'ISM Code', 'SOLAS Ch. IX / Res. A.741(18)'),
  ('ISPS', 'International Ship and Port Facility Security Code', 'ISPS Code', 'SOLAS Ch. XI-2'),
  ('MLC_2006', 'Maritime Labour Convention, 2006', 'MLC 2006', 'ILO MLC 2006'),
  ('ILO92', 'Accommodation of Crews Convention (Revised), 1949 (No. 92)', 'ILO C092', 'ILO C092'),
  ('ILO133', 'Accommodation of Crews (Supplementary Provisions) Convention, 1970 (No. 133)', 'ILO C133', 'ILO C133'),
  ('ILO152', 'Occupational Safety and Health (Dock Work) Convention, 1979 (No. 152)', 'ILO C152', 'ILO C152'),
  ('HONG_KONG', 'Hong Kong International Convention for the Safe and Environmentally Sound Recycling of Ships, 2009', 'HKC 2009', 'HONG KONG 2009'),
  ('NAIROBI_WRC', 'Nairobi International Convention on the Removal of Wrecks, 2007', 'WRC 2007', 'NAIROBI WRC 2007'),
  ('CLC_92', 'International Convention on Civil Liability for Oil Pollution Damage, 1992', 'CLC 1992', 'CLC 1992'),
  ('BUNKER_2001', 'International Convention on Civil Liability for Bunker Oil Pollution Damage, 2001', 'BUNKERS 2001', 'BUNKERS 2001'),
  ('PAL_2002', 'Athens Convention relating to the Carriage of Passengers and their Luggage by Sea, 2002', 'PAL 2002', 'PAL 2002'),
  ('STCW', 'International Convention on Standards of Training, Certification and Watchkeeping for Seafarers, 1978', 'STCW 1978', 'STCW 1978')
on conflict (code) do update
  set name = excluded.name,
      short_name = excluded.short_name,
      imo_instrument = excluded.imo_instrument;

update core.certificate_type
   set convention_code = case code
     when 'SC' then 'SOLAS'
     when 'SE' then 'SOLAS'
     when 'SR' then 'SOLAS'
     when 'CSS' then 'SOLAS'
     when 'PSS' then 'SOLAS'
     when 'DG' then 'SOLAS'
     when 'HSC' then 'SOLAS'
     when 'DSC' then 'SOLAS'
     when 'IMSBC' then 'SOLAS'
     when 'INF' then 'SOLAS'
     when 'IP' then 'SOLAS'
     when 'MODU' then 'SOLAS'
     when 'POLAR' then 'SOLAS'
     when 'SPS' then 'SOLAS'
     when 'IGC' then 'SOLAS'
     when 'LL' then 'LOAD_LINES'
     when 'TM' then 'TONNAGE_69'
     when 'OPP' then 'MARPOL_I'
     when 'OPP-T' then 'MARPOL_I'
     when 'NLS' then 'MARPOL_II'
     when 'IBC' then 'MARPOL_II'
     when 'SPP' then 'MARPOL_IV'
     when 'GPP' then 'MARPOL_V'
     when 'APP' then 'MARPOL_VI'
     when 'EE' then 'MARPOL_VI'
     when 'FDCS' then 'MARPOL_VI'
     when 'AFS' then 'AFS'
     when 'BWM' then 'BWM'
     when 'DOC' then 'ISM'
     when 'SMC' then 'ISM'
     when 'ISPS' then 'ISPS'
     when 'MLC' then 'MLC_2006'
     when 'ILO92' then 'ILO92'
     when 'ILO133' then 'ILO133'
     when 'ILO152' then 'ILO152'
     when 'RECYCL_HKC' then 'HONG_KONG'
     else null
   end;

insert into core.plan_approval_type (code, name, category, certificate_type_code, convention_code, description)
values
  ('INTACT_STAB', 'Intact Stability Booklet', 'stability', 'LL', 'LOAD_LINES', 'Intact stability booklet and inclining experiment / lightweight survey report.'),
  ('DAMAGE_STAB', 'Damage Stability & Control Plan', 'stability', 'SC', 'SOLAS', 'Probabilistic/deterministic damage stability calculations and damage control booklet/plan.'),
  ('FREEBOARD_CALC', 'Freeboard Assignment & Conditions of Assignment', 'stability', 'LL', 'LOAD_LINES', 'Load line freeboard calculation and closing appliances plan.'),
  ('TONNAGE_CALC', 'International Tonnage Calculation', 'structural', 'TM', 'TONNAGE_69', 'Gross and net tonnage calculation under ITC 1969.'),
  ('STRUCTURAL_FIRE_PROT', 'Structural Fire Protection & Escape Plan', 'fire_safety', 'SC', 'SOLAS', 'Fire integrity divisions, insulation, ventilation, and means of escape drawings.'),
  ('FIRE_CONTROL_PLAN', 'Fire Control & Fire-Fighting Arrangement Plan', 'fire_safety', 'SE', 'SOLAS', 'Fire detection, fixed extinguishing systems, and fire-fighting equipment arrangement.'),
  ('LSA_ARRANGEMENT', 'Life-Saving Appliances Arrangement Plan', 'lsa', 'SE', 'SOLAS', 'Lifeboats, liferafts, rescue boats, launching appliances, and muster station arrangement.'),
  ('NAV_LIGHTS_ARR', 'Navigation Lights, Shapes & Sound Signals Plan', 'lsa', 'SE', 'COLREG_72', 'COLREG navigation lights and shapes arrangement drawings.'),
  ('SOPEP', 'Shipboard Oil Pollution Emergency Plan (SOPEP)', 'pollution', 'OPP', 'MARPOL_I', 'MARPOL Annex I Reg. 37 shipboard oil pollution emergency plan.'),
  ('SMPEP', 'Shipboard Marine Pollution Emergency Plan (SMPEP)', 'pollution', 'NLS', 'MARPOL_II', 'MARPOL Annex II Reg. 17 marine pollution emergency plan for noxious liquid substances.'),
  ('ODME_MANUAL', 'Oil Discharge Monitoring & Control Manual (ODME)', 'pollution', 'OPP-T', 'MARPOL_I', 'MARPOL Annex I oil discharge monitoring and control system operational manual.'),
  ('COW_MANUAL', 'Crude Oil Washing Operations & Equipment Manual', 'pollution', 'OPP-T', 'MARPOL_I', 'MARPOL Annex I crude oil washing system operations manual.'),
  ('P_AND_A_MANUAL', 'Procedures and Arrangements (P&A) Manual', 'pollution', 'NLS', 'MARPOL_II', 'MARPOL Annex II Procedures and Arrangements Manual for chemical tankers.'),
  ('BWMP', 'Ballast Water Management Plan (BWMP)', 'pollution', 'BWM', 'BWM', 'BWM Convention Reg. B-1 ship-specific ballast water management plan.'),
  ('SEEMP', 'Ship Energy Efficiency Management Plan (SEEMP)', 'energy_efficiency', 'EE', 'MARPOL_VI', 'MARPOL Annex VI SEEMP Part I/II/III confirmation and plan review.'),
  ('EEDI_EEXI_FILE', 'EEDI / EEXI Technical File', 'energy_efficiency', 'EE', 'MARPOL_VI', 'MARPOL Annex VI Attained EEDI/EEXI Technical File and power limitation documentation.'),
  ('NOX_TECH_FILE', 'NOx Technical File / EIAPP', 'energy_efficiency', 'APP', 'MARPOL_VI', 'MARPOL Annex VI NOx Technical Code engine technical file approval.'),
  ('SSP', 'Ship Security Plan (SSP)', 'security', 'ISPS', 'ISPS', 'ISPS Code Part A Ship Security Plan review and approval.'),
  ('CSM', 'Cargo Securing Manual (CSM)', 'cargo', 'SC', 'SOLAS', 'SOLAS Ch. VI/VII Cargo Securing Manual for non-bulk cargoes.'),
  ('GRAIN_MANUAL', 'Grain Loading Stability Manual', 'cargo', 'SC', 'SOLAS', 'SOLAS Ch. VI International Grain Code loading manual.'),
  ('DG_ARRANGEMENT', 'Dangerous Goods Arrangement & Equipment Plan', 'cargo', 'DG', 'SOLAS', 'SOLAS Reg. II-2/19 dangerous goods spaces and equipment compliance drawings.'),
  ('IHM_PART_I', 'Inventory of Hazardous Materials (IHM Part I)', 'pollution', 'RECYCL_HKC', 'HONG_KONG', 'Hong Kong Convention / EU SRR Inventory of Hazardous Materials Part I verification.'),
  ('CYBER_RESIL_PLAN', 'Cyber Resilience Design & CBS Inventory Appraisal (IACS UR E26)', 'cyber_resilience', 'CL', null, 'IACS UR E26 whole-ship cyber resilience architecture, network segmentation, and CBS asset inventory plan appraisal.'),
  ('YACHT_COM_PLANS', 'Large Commercial Yacht Code Design & Stability Appraisal', 'stability', 'YACHT_COM', null, 'Commercial yacht structural, stability, fire protection, and LSA plan appraisal under REG YC Part A / CYC / MI-103.'),
  ('YACHT_PAX_PLANS', 'Passenger Yacht Code Design & Stability Appraisal', 'stability', 'YACHT_PAX', null, 'Passenger yacht subdivision, damage stability, SRtP, fire, and LSA plan appraisal under REG YC Part B / PYC.')
on conflict (code) do update
  set name = excluded.name,
      category = excluded.category,
      certificate_type_code = excluded.certificate_type_code,
      convention_code = excluded.convention_code,
      description = excluded.description;

insert into audit_trail.event_type (code, description, regulated, reason_required, retention_class) values
  ('flag.convention_applicability.created', 'Flag convention applicability draft created', true, false, 'RC-1'),
  ('flag.convention_applicability.submitted', 'Flag convention applicability submitted for four-eyes review', true, false, 'RC-1'),
  ('flag.convention_applicability.approved', 'Flag convention applicability approved and activated', true, false, 'RC-1'),
  ('flag.ro_instrument.created', 'RO legal delegation instrument draft created', true, false, 'RC-1'),
  ('flag.ro_instrument.submitted', 'RO legal delegation instrument submitted for four-eyes review', true, false, 'RC-1'),
  ('flag.ro_instrument.approved', 'RO legal delegation instrument approved and activated', true, false, 'RC-1'),
  ('flag.ro_instrument.suspended', 'RO legal delegation instrument suspended', true, true, 'RC-1'),
  ('flag.matrix.updated', 'Flag delegation authorization matrix updated on draft instrument', true, false, 'RC-1'),
  ('flag.case_authorization.created', 'Vessel case-by-case flag authorization draft created', true, false, 'RC-1'),
  ('flag.case_authorization.approved', 'Vessel case-by-case flag authorization approved and activated', true, false, 'RC-1'),
  ('fleet.external_admin_certificate.created', 'Survey recommendation queued for Flag Administration issuance', true, false, 'RC-2'),
  ('fleet.external_admin_certificate.submitted', 'Survey recommendation submitted to Flag Administration', true, false, 'RC-2'),
  ('fleet.external_admin_certificate.issued', 'Flag Administration certificate issuance recorded', true, false, 'RC-2')
on conflict (code) do nothing;

-- ADR-0043: Retroactive Requirements Management audit event types
insert into audit_trail.event_type (code, description, regulated, reason_required, retention_class) values
  ('core.retroactive_requirement.created', 'Retroactive requirement draft created', true, false, 'RC-1'),
  ('core.retroactive_requirement.updated', 'Retroactive requirement draft updated', true, false, 'RC-1'),
  ('core.retroactive_requirement.published', 'Retroactive requirement approved and published', true, true, 'RC-1'),
  ('core.retroactive_requirement.withdrawn', 'Retroactive requirement withdrawn', true, true, 'RC-1'),
  ('core.retroactive_requirement.superseded', 'Retroactive requirement superseded', true, true, 'RC-1'),
  ('core.retroactive_requirement.rolled_out', 'Retroactive requirement rolled out to fleet', true, false, 'RC-2'),
  ('fleet.ship.retroactive_requirements_synced', 'Published retroactive requirements re-evaluated for ship', true, false, 'RC-2'),
  ('fleet.ship_retroactive_requirement.status_changed', 'Ship retroactive requirement applicability or exemption status updated', true, true, 'RC-2')
on conflict (code) do nothing;

-- ADR-0045 starter published RML certificate templates
insert into core.certificate_template (
  code, name, version, cert_code, flag_code, validity_type, document_outcome_code,
  category, internal_category, status, rml_content, rml_sha256, field_schema,
  description, published_at, is_active
) values (
  'CL-STD',
  'Standard Certificate of Classification',
  '1.0',
  'CL',
  null,
  null,
  null,
  'IC',
  'CL',
  'published',
  $rml_cl$<?xml version="1.0" encoding="utf-8" standalone="no"?>
<document filename="classification-certificate.pdf">
  <docinit>
    <color id="navy" value="#0f2942"/>
    <color id="slate" value="#475569"/>
    <color id="line" value="#cbd5e1"/>
    <color id="bg" value="#f8fafc"/>
  </docinit>
  <template pageSize="(595.27, 841.89)" leftMargin="42" rightMargin="42" topMargin="46" bottomMargin="56">
    <pageTemplate id="main">
      <frame id="body" x1="42" y1="62" width="511.27" height="726"/>
      <pageGraphics>
        <stroke color="navy"/>
        <lines>42 54 553.27 54</lines>
        <setFont name="Helvetica" size="7.5"/>
        <fill color="slate"/>
        <drawString x="42" y="40">UTN: {{cert.utn}}  |  Verify: {{verify.url}}</drawString>
        <drawRightString x="553.27" y="40">Certificate No. {{cert.certificateNo}} (Rev {{cert.version}}) — Page <pageNumber/> of <pageCount/></drawRightString>
      </pageGraphics>
    </pageTemplate>
  </template>
  <stylesheet>
    <paraStyle name="Society" fontName="Helvetica-Bold" fontSize="13" leading="16" alignment="CENTER" textColor="navy"/>
    <paraStyle name="Title" fontName="Helvetica-Bold" fontSize="16" leading="20" alignment="CENTER" textColor="navy" spaceBefore="6" spaceAfter="4"/>
    <paraStyle name="Subtitle" fontName="Helvetica" fontSize="9.5" leading="13" alignment="CENTER" textColor="slate" spaceAfter="10"/>
    <paraStyle name="Heading" fontName="Helvetica-Bold" fontSize="10" leading="13" textColor="navy" spaceBefore="10" spaceAfter="4"/>
    <paraStyle name="Body" fontName="Helvetica" fontSize="9" leading="13" textColor="#0f172a"/>
    <paraStyle name="Small" fontName="Helvetica" fontSize="8" leading="11" textColor="slate"/>
    <blockTableStyle id="Grid">
      <lineStyle kind="GRID" colorName="line" thickness="0.5"/>
      <blockBackground colorName="bg" start="0,0" stop="0,-1"/>
      <blockBackground colorName="bg" start="2,0" stop="2,-1"/>
      <blockPadding length="5"/>
      <blockValign value="MIDDLE"/>
    </blockTableStyle>
    <blockTableStyle id="EndorseTable">
      <lineStyle kind="GRID" colorName="line" thickness="0.5"/>
      <blockBackground colorName="navy" start="0,0" stop="-1,0"/>
      <blockTextColor colorName="#ffffff" start="0,0" stop="-1,0"/>
      <blockFont name="Helvetica-Bold" size="8" start="0,0" stop="-1,0"/>
      <blockFont name="Helvetica" size="8" start="0,1" stop="-1,-1"/>
      <blockPadding length="4"/>
    </blockTableStyle>
  </stylesheet>
  <story>
    <para style="Society">MARITIME MANAGEMENT SOCIETY ({{cert.issuingSocietyCode}})</para>
    <para style="Title">CERTIFICATE OF CLASSIFICATION</para>
    <para style="Subtitle">{{cert.validityTypeName}} Certificate  ·  No. {{cert.certificateNo}}  ·  UTN {{cert.utn}}</para>
    <hr width="100%" thickness="1.2" color="navy" spaceAfter="8"/>
    <para style="Heading">1. Particulars of Ship</para>
    <blockTable colWidths="110,145,110,146" style="Grid">
      <tr><td><b>Name of Ship</b></td><td>{{ship.name}}</td><td><b>IMO Number</b></td><td>{{ship.imoNumber}}</td></tr>
      <tr><td><b>Distinctive No. / Letters</b></td><td>{{ship.callSign}}</td><td><b>Port of Registry</b></td><td>{{ship.portOfRegistry}}</td></tr>
      <tr><td><b>Flag</b></td><td>{{flag.fullname}}</td><td><b>Gross Tonnage</b></td><td>{{ship.grossTonnage}}</td></tr>
      <tr><td><b>Date of Build</b></td><td>{{ship.buildDate}}</td><td><b>Registered Owner</b></td><td>{{party.owner.name}}</td></tr>
    </blockTable>
    <para style="Heading">2. Class Notations &amp; Service Restrictions</para>
    <para style="Body"><b>Assigned Class Notations:</b> {{ship.classNotations}}</para>
    <para style="Body"><b>Trading / Navigation Area:</b> {{form.navigation_area}}</para>
    <para style="Body"><b>Special Remarks:</b> {{form.special_remarks}}</para>
    <para style="Heading">3. Certification &amp; Validity</para>
    <para style="Body">This is to certify that the above-mentioned ship has been surveyed in accordance with the Rules of {{cert.issuingSocietyCode}} and found to be in compliance with the requirements for the class assigned.</para>
    <spacer length="6"/>
    <blockTable colWidths="120,135,120,136" style="Grid">
      <tr><td><b>Date of Issue</b></td><td>{{cert.issueDate}}</td><td><b>Valid Until</b></td><td>{{cert.expiryDate}}</td></tr>
      <tr><td><b>Place of Issue</b></td><td>{{cert.placeOfIssue}}</td><td><b>Extended Until</b></td><td>{{cert.extendedDate}}</td></tr>
    </blockTable>
    <para style="Heading">4. Endorsements</para>
    <blockTable colWidths="110,95,120,186" style="EndorseTable">
      <tr><td>Survey / Kind</td><td>Date</td><td>Place</td><td>Remarks</td></tr>
      {{#each endorsements}}
      <tr><td>{{this.kind}}</td><td>{{this.endorsedDate}}</td><td>{{this.placeEndorsed}}</td><td>{{this.remarks}}</td></tr>
      {{/each}}
    </blockTable>
    <spacer length="12"/>
    <blockTable colWidths="390,121">
      <tr>
        <td>
          <para style="Small"><b>Electronic Certificate Verification (IMO FAL.5/Circ.39/Rev.2)</b></para>
          <para style="Small">Scan the QR code or visit {{verify.url}} with UTN {{cert.utn}} to verify authenticity and current status.</para>
        </td>
        <td><barCode type="qrcode" text="false" height="72" width="72">{{verify.url}}</barCode></td>
      </tr>
    </blockTable>
  </story>
</document>$rml_cl$,
  'e47973f63f159b914c6784e8a86e268255be762e4b0aa269c7ee42de23ba4a53',
  '[{"key":"navigation_area","label":"Trading / Navigation Area","type":"text","section":"Class Particulars","required":false,"defaultValue":"Unrestricted Navigation"},{"key":"special_remarks","label":"Special Remarks","type":"textarea","section":"Class Particulars","required":false}]'::jsonb,
  'Standard Classification Certificate template with endorsements table and IMO FAL.5/Circ.39/Rev.2 QR verification.',
  now(),
  true
), (
  'LL-STD',
  'International Load Line Certificate (1966)',
  '1.0',
  'LL',
  null,
  null,
  'CONVENTION_CERT',
  'IC',
  'ST',
  'published',
  $rml_ll$<?xml version="1.0" encoding="utf-8" standalone="no"?>
<document filename="load-line-certificate.pdf">
  <docinit>
    <color id="navy" value="#0f2942"/>
    <color id="slate" value="#475569"/>
    <color id="line" value="#cbd5e1"/>
    <color id="bg" value="#f8fafc"/>
  </docinit>
  <template pageSize="(595.27, 841.89)" leftMargin="42" rightMargin="42" topMargin="42" bottomMargin="52">
    <pageTemplate id="main">
      <frame id="body" x1="42" y1="58" width="511.27" height="736"/>
      <pageGraphics>
        <stroke color="navy"/>
        <lines>42 50 553.27 50</lines>
        <setFont name="Helvetica" size="7.5"/>
        <fill color="slate"/>
        <drawString x="42" y="36">UTN: {{cert.utn}}  |  Verify: {{verify.url}}</drawString>
        <drawRightString x="553.27" y="36">ILLC No. {{cert.certificateNo}} — Page <pageNumber/> of <pageCount/></drawRightString>
      </pageGraphics>
    </pageTemplate>
  </template>
  <stylesheet>
    <paraStyle name="Society" fontName="Helvetica-Bold" fontSize="10.5" leading="13" alignment="CENTER" textColor="navy"/>
    <paraStyle name="Title" fontName="Helvetica-Bold" fontSize="14.5" leading="18" alignment="CENTER" textColor="navy" spaceBefore="3" spaceAfter="3"/>
    <paraStyle name="Subtitle" fontName="Helvetica" fontSize="8.5" leading="11" alignment="CENTER" textColor="slate" spaceAfter="6"/>
    <paraStyle name="Heading" fontName="Helvetica-Bold" fontSize="9.5" leading="12.5" textColor="navy" spaceBefore="6" spaceAfter="3"/>
    <paraStyle name="Body" fontName="Helvetica" fontSize="9" leading="12" textColor="#0f172a"/>
    <paraStyle name="Small" fontName="Helvetica" fontSize="8" leading="10.5" textColor="slate"/>
    <blockTableStyle id="Grid">
      <lineStyle kind="GRID" colorName="line" thickness="0.5"/>
      <blockBackground colorName="bg" start="0,0" stop="0,-1"/>
      <blockBackground colorName="bg" start="2,0" stop="2,-1"/>
      <blockPadding length="4.5"/>
    </blockTableStyle>
  </stylesheet>
  <story>
    <para style="Society">ISSUED UNDER THE AUTHORITY OF THE GOVERNMENT OF {{flag.fullname}}</para>
    <para style="Title">INTERNATIONAL LOAD LINE CERTIFICATE (1966)</para>
    <para style="Subtitle">{{cert.validityTypeName}}  ·  Certificate No. {{cert.certificateNo}}  ·  UTN {{cert.utn}}</para>
    <hr width="100%" thickness="1.2" color="navy" spaceAfter="6"/>
    <para style="Heading">1. Ship Particulars</para>
    <blockTable colWidths="115,140,115,141" style="Grid">
      <tr><td><b>Name of Ship</b></td><td>{{ship.name}}</td><td><b>IMO Number</b></td><td>{{ship.imoNumber}}</td></tr>
      <tr><td><b>Port of Registry</b></td><td>{{ship.portOfRegistry}}</td><td><b>Length (L)</b></td><td>{{ship.length}} m</td></tr>
      <tr><td><b>Freeboard Assigned As</b></td><td>{{form.freeboard_ship_type}}</td><td><b>Type of Ship</b></td><td>{{form.illc_type}}</td></tr>
    </blockTable>
    <para style="Heading">2. Freeboard from Deck Line (mm)</para>
    <blockTable colWidths="140,115,140,116" style="Grid">
      <tr><td><b>Tropical (T)</b></td><td>{{form.freeboard_tropical_mm}} mm</td><td><b>Summer (S)</b></td><td>{{form.freeboard_summer_mm}} mm</td></tr>
      <tr><td><b>Winter (W)</b></td><td>{{form.freeboard_winter_mm}} mm</td><td><b>Winter North Atlantic (WNA)</b></td><td>{{form.freeboard_wna_mm}} mm</td></tr>
      <tr><td><b>Fresh Water Allowance (FWA)</b></td><td>{{form.fresh_water_allowance_mm}} mm</td><td><b>Deck Line Position</b></td><td>{{form.deck_line_position}}</td></tr>
    </blockTable>
    <para style="Heading">3. Load Line Mark (ILLC 1966, Regulation 5–6)</para>
    <illustration width="511" height="148">
      <!-- Outer diagram frame -->
      <stroke color="line"/>
      <lineMode width="0.6"/>
      <rect x="0" y="0" width="511" height="148" fill="no" stroke="yes"/>

      <!-- Deck line above Plimsoll ring -->
      <stroke color="navy"/>
      <lineMode width="2.6"/>
      <lines>231 124 279 124</lines>
      <fill color="slate"/>
      <setFont name="Helvetica" size="7.5"/>
      <drawCentredString x="255" y="131">Deck Line</drawCentredString>

      <!-- Vertical reference dimension from Deck Line to Summer Line -->
      <stroke color="line"/>
      <lineMode width="0.6"/>
      <lines>255 122 255 88</lines>

      <!-- Plimsoll Ring (center 255, 62, radius 22) & horizontal line through center -->
      <stroke color="navy"/>
      <lineMode width="2.6"/>
      <circle x="255" y="62" radius="22" fill="no" stroke="yes"/>
      <lines>218 62 292 62</lines>

      <!-- Assigning authority initials left & right of ring -->
      <fill color="navy"/>
      <setFont name="Helvetica-Bold" size="11.5"/>
      <drawRightString x="228" y="67">{{form.mark_left}}</drawRightString>
      <drawString x="282" y="67">{{form.mark_right}}</drawString>

      <!-- Thin alignment guide from ring center to Summer (S) bar -->
      <stroke color="line"/>
      <lineMode width="0.6"/>
      <lines>294 62 336 62</lines>

      <!-- Standard Load Line Grid (forward of ring / right side) -->
      <stroke color="navy"/>
      <lineMode width="2.2"/>
      {{#if form.has_wna}}
      <lines>338 28 338 98</lines>
      {{/if}}
      {{#unless form.has_wna}}
      <lines>338 46 338 98</lines>
      {{/unless}}
      <!-- TF & F (left of vertical stem) -->
      <lines>318 98 338 98</lines>
      <lines>318 82 338 82</lines>
      <!-- T, S, W (right of vertical stem) -->
      <lines>338 78 358 78</lines>
      <lines>338 62 358 62</lines>
      <lines>338 46 358 46</lines>
      {{#if form.has_wna}}
      <lines>338 28 358 28</lines>
      {{/if}}

      <fill color="navy"/>
      <setFont name="Helvetica-Bold" size="8.5"/>
      <drawRightString x="314" y="95">TF</drawRightString>
      <drawRightString x="314" y="79">F</drawRightString>
      <drawString x="362" y="75">T</drawString>
      <drawString x="362" y="59">S</drawString>
      <drawString x="362" y="43">W</drawString>
      {{#if form.has_wna}}
      <drawString x="362" y="25">WNA</drawString>
      {{/if}}

      {{#if form.has_timber}}
      <!-- Timber Load Line Grid (abaft ring / left side) -->
      <stroke color="navy"/>
      <lineMode width="2.2"/>
      {{#if form.has_wna}}
      <lines>172 34 172 104</lines>
      {{/if}}
      {{#unless form.has_wna}}
      <lines>172 52 172 104</lines>
      {{/unless}}
      <!-- LTF & LF (right of timber stem) -->
      <lines>172 104 192 104</lines>
      <lines>172 88 192 88</lines>
      <!-- LT, LS, LW (left of timber stem) -->
      <lines>152 84 172 84</lines>
      <lines>152 68 172 68</lines>
      <lines>152 52 172 52</lines>
      {{#if form.has_wna}}
      <lines>152 34 172 34</lines>
      {{/if}}

      <fill color="navy"/>
      <setFont name="Helvetica-Bold" size="8.5"/>
      <drawString x="196" y="101">LTF</drawString>
      <drawString x="196" y="85">LF</drawString>
      <drawRightString x="148" y="81">LT</drawRightString>
      <drawRightString x="148" y="65">LS</drawRightString>
      <drawRightString x="148" y="49">LW</drawRightString>
      {{#if form.has_wna}}
      <drawRightString x="148" y="31">LWNA</drawRightString>
      {{/if}}
      {{/if}}

      <!-- Footer legend inside illustration -->
      <fill color="slate"/>
      <setFont name="Helvetica" size="7.5"/>
      <drawString x="10" y="9">Summer Freeboard (S): {{form.freeboard_summer_mm}} mm  ·  FWA: {{form.fresh_water_allowance_mm}} mm</drawString>
      <drawRightString x="501" y="9">Upper edge of line through centre of ring</drawRightString>
    </illustration>
    <para style="Heading">4. Validity</para>
    <blockTable colWidths="120,135,120,136" style="Grid">
      <tr><td><b>Date of Issue</b></td><td>{{cert.issueDate}}</td><td><b>Valid Until</b></td><td>{{cert.expiryDate}}</td></tr>
      <tr><td><b>Place of Issue</b></td><td>{{cert.placeOfIssue}}</td><td><b>Extended Until</b></td><td>{{cert.extendedDate}}</td></tr>
    </blockTable>
    <spacer length="8"/>
    <blockTable colWidths="390,121">
      <tr>
        <td>
          <para style="Small"><b>Electronic Certificate Verification (IMO FAL.5/Circ.39/Rev.2)</b></para>
          <para style="Small">Verify online at {{verify.url}} using UTN {{cert.utn}}.</para>
        </td>
        <td><barCode type="qrcode" text="false" height="68" width="68">{{verify.url}}</barCode></td>
      </tr>
    </blockTable>
  </story>
</document>$rml_ll$,
  '1a9d65e2c2e50600ba326594ade2e9d3ba6ed02141d527826f4fe128606bcc21',
  '[{"key":"freeboard_ship_type","label":"Freeboard Assigned As","type":"text","section":"Load Line Particulars","required":true,"defaultValue":"New Ship"},{"key":"illc_type","label":"Type of Ship (A / B / B-60 / B-100)","type":"text","section":"Load Line Particulars","required":true,"defaultValue":"Type B"},{"key":"mark_left","label":"Load Line Mark Left Letters","type":"text","section":"Load Line Mark","required":true,"defaultValue":"M"},{"key":"mark_right","label":"Load Line Mark Right Letters","type":"text","section":"Load Line Mark","required":true,"defaultValue":"S"},{"key":"has_wna","label":"Show WNA (Winter North Atlantic) Mark","type":"checkbox","section":"Load Line Mark","required":false,"defaultValue":"Yes"},{"key":"has_timber","label":"Show Timber Load Line Marks (LTF/LF/LT/LS/LW)","type":"checkbox","section":"Load Line Mark","required":false,"defaultValue":"No"},{"key":"freeboard_tropical_mm","label":"Tropical Freeboard (mm)","type":"number","section":"Freeboards","required":true},{"key":"freeboard_summer_mm","label":"Summer Freeboard (mm)","type":"number","section":"Freeboards","required":true},{"key":"freeboard_winter_mm","label":"Winter Freeboard (mm)","type":"number","section":"Freeboards","required":true},{"key":"freeboard_wna_mm","label":"Winter North Atlantic (mm)","type":"number","section":"Freeboards","required":false},{"key":"fresh_water_allowance_mm","label":"Fresh Water Allowance (mm)","type":"number","section":"Freeboards","required":true},{"key":"deck_line_position","label":"Deck Line Position","type":"text","section":"Freeboards","required":false,"defaultValue":"Upper edge of freeboard deck"}]'::jsonb,
  'Standard ILLC 1966 Load Line Certificate template with reusable freeboard profile fields and QR verification.',
  now(),
  true
)
on conflict (code) do nothing;

-- ============================================================================
-- ADR-0046: Audit events, IMO Certificate Applicability Rules, & TOCA-01
-- ============================================================================
insert into audit_trail.event_type (code, description, regulated, reason_required, retention_class) values
  ('fleet.ship.particulars_updated', 'Vessel particulars, delivery date, or flag updated via controlled RPC', true, true, 'RC-3'),
  ('fleet.ship.additional_type_updated', 'Additional vessel type added or removed on multi-type ship', true, true, 'RC-3'),
  ('fleet.ship.applicability_assessed', 'Vessel regulatory applicability assessment created', true, false, 'RC-2'),
  ('fleet.ship.applicability_approved', 'Vessel regulatory applicability assessment approved by Head Office', true, true, 'RC-2'),
  ('fleet.ship.applicability_activated', 'Approved vessel regulatory applicability materialized to survey cycles', true, true, 'RC-2'),
  ('survey.class_admission.created', 'Class admission / TOCA / Change of Flag assessment created', true, false, 'RC-2'),
  ('survey.class_admission.scope_approved', 'Class admission / TOCA survey scope approved by Head Office', true, true, 'RC-2'),
  ('survey.class_admission.decided', 'Staged class admission decision recorded (interim, final entry, withdraw, reject)', true, true, 'RC-1'),
  ('survey.class_admission.requirement_added', 'Custom class admission blocker/requirement added to assessment', true, true, 'RC-2'),
  ('survey.class_admission.requirement_removed', 'Open custom class admission blocker/requirement removed from assessment', true, true, 'RC-2'),
  ('core.class_admission_standing_rule.upserted', 'Class admission standing overlay rule created or updated', true, true, 'RC-2'),
  ('core.class_admission_standing_rule.toggled', 'Class admission standing overlay rule activated or deactivated', true, true, 'RC-2'),
  ('core.class_admission_standing_rule.condition_added', 'Ship applicability condition added to class admission standing rule', true, true, 'RC-2'),
  ('core.class_admission_standing_rule.condition_removed', 'Ship applicability condition removed from class admission standing rule', true, true, 'RC-2'),
  ('fleet.ship.flag_changed', 'Vessel flag administration changed via controlled Change-of-Flag transition', true, true, 'RC-1'),
  ('survey.class_admission.request_created', 'TOCA / Change-of-Flag survey request created from approved class admission scope', true, false, 'RC-2'),
  ('core.certificate_applicability_rule.created', 'Certificate applicability condition rule created', true, true, 'RC-2'),
  ('core.certificate_applicability_rule.deleted', 'Certificate applicability condition rule deleted', true, true, 'RC-2')
on conflict (code) do update
  set description = excluded.description,
      regulated = excluded.regulated,
      reason_required = excluded.reason_required,
      retention_class = excluded.retention_class;

do $$
declare
  v_toca_cat_id integer;
  v_toca_ver_id uuid;
  v_sec_hull integer;
  v_sec_mach integer;
  v_sec_docs integer;
begin
  -- Seed canonical IMO certificate applicability conditions (idempotent)
  if not exists (select 1 from core.certificate_type_applicability_condition) then
    insert into core.certificate_type_applicability_condition
      (certificate_type_code, condition_type, condition_operator, condition_value, condition_group, clause_reference)
    values
      -- Class (CL): all classed/applicant vessels > 0 GT
      ('CL', 'gt_gte', 'eq', '1', 1, 'Classification Rules'),
      -- SOLAS Cargo Ship Safety Construction (SC): international, >= 500 GT, <= 12 passengers
      ('SC', 'is_international_voyage', 'eq', 'true', 1, 'SOLAS Ch. I Reg. 12'),
      ('SC', 'gt_gte', 'eq', '500', 1, 'SOLAS Ch. I Reg. 12'),
      ('SC', 'max_passengers_lte', 'eq', '12', 1, 'SOLAS Ch. I Reg. 2(f)'),
      -- SOLAS Cargo Ship Safety Equipment (SE): international, >= 500 GT, <= 12 passengers
      ('SE', 'is_international_voyage', 'eq', 'true', 1, 'SOLAS Ch. I Reg. 12'),
      ('SE', 'gt_gte', 'eq', '500', 1, 'SOLAS Ch. I Reg. 12'),
      ('SE', 'max_passengers_lte', 'eq', '12', 1, 'SOLAS Ch. I Reg. 2(f)'),
      -- SOLAS Cargo Ship Safety Radio (SR): international, >= 300 GT, <= 12 passengers
      ('SR', 'is_international_voyage', 'eq', 'true', 1, 'SOLAS Ch. IV Reg. 1'),
      ('SR', 'gt_gte', 'eq', '300', 1, 'SOLAS Ch. IV Reg. 1'),
      ('SR', 'max_passengers_lte', 'eq', '12', 1, 'SOLAS Ch. I Reg. 2(f)'),
      -- SOLAS Passenger Ship Safety (PSS): international, > 12 passengers
      ('PSS', 'is_international_voyage', 'eq', 'true', 1, 'SOLAS Ch. I Reg. 12'),
      ('PSS', 'max_passengers_gt', 'eq', '12', 1, 'SOLAS Ch. I Reg. 2(f)'),
      -- ILLC 1966/1988 (LL): international, Length >= 24 m
      ('LL', 'is_international_voyage', 'eq', 'true', 1, 'ILLC 1966 Art. 4 / 5'),
      ('LL', 'length_gte', 'eq', '24', 1, 'ILLC 1966 Art. 5(2)(c)'),
      -- ITC 1969 (TM): international, Length >= 24 m
      ('TM', 'is_international_voyage', 'eq', 'true', 1, 'ITC 1969 Art. 4(1)(b)'),
      ('TM', 'length_gte', 'eq', '24', 1, 'ITC 1969 Art. 4(1)(b)'),
      -- MARPOL Annex I IOPP Form A (OPP): international, non-oil-tanker >= 400 GT
      ('OPP', 'is_international_voyage', 'eq', 'true', 1, 'MARPOL Annex I Reg. 7'),
      ('OPP', 'gt_gte', 'eq', '400', 1, 'MARPOL Annex I Reg. 7'),
      ('OPP', 'vessel_type_iacs', 'neq', 'OT', 1, 'MARPOL Annex I Form A'),
      -- MARPOL Annex I IOPP Form B (OPP-T): international oil tanker >= 150 GT
      ('OPP-T', 'is_international_voyage', 'eq', 'true', 1, 'MARPOL Annex I Reg. 7'),
      ('OPP-T', 'gt_gte', 'eq', '150', 1, 'MARPOL Annex I Reg. 7'),
      ('OPP-T', 'vessel_type_iacs', 'eq', 'OT', 1, 'MARPOL Annex I Form B'),
      -- MARPOL Annex II (NLS) & IBC: chemical tankers
      ('NLS', 'is_international_voyage', 'eq', 'true', 1, 'MARPOL Annex II Reg. 9'),
      ('NLS', 'vessel_type_iacs', 'eq', 'CT', 1, 'MARPOL Annex II Reg. 9'),
      ('IBC', 'is_international_voyage', 'eq', 'true', 1, 'IBC Code Ch. 1'),
      ('IBC', 'vessel_type_iacs', 'eq', 'CT', 1, 'IBC Code Ch. 1'),
      -- IGC: gas carriers
      ('IGC', 'is_international_voyage', 'eq', 'true', 1, 'IGC Code Ch. 1'),
      ('IGC', 'vessel_type_iacs', 'eq', 'GT', 1, 'IGC Code Ch. 1'),
      -- MARPOL Annex IV ISPP (SPP): Group 1 (>= 400 GT) OR Group 2 (> 15 persons)
      ('SPP', 'is_international_voyage', 'eq', 'true', 1, 'MARPOL Annex IV Reg. 2.1.1'),
      ('SPP', 'gt_gte', 'eq', '400', 1, 'MARPOL Annex IV Reg. 2.1.1'),
      ('SPP', 'is_international_voyage', 'eq', 'true', 2, 'MARPOL Annex IV Reg. 2.1.2'),
      ('SPP', 'certified_persons_gt', 'eq', '15', 2, 'MARPOL Annex IV Reg. 2.1.2'),
      -- MARPOL Annex VI IAPP (APP) & IEE (EE): international >= 400 GT
      ('APP', 'is_international_voyage', 'eq', 'true', 1, 'MARPOL Annex VI Reg. 6'),
      ('APP', 'gt_gte', 'eq', '400', 1, 'MARPOL Annex VI Reg. 6'),
      ('EE', 'is_international_voyage', 'eq', 'true', 1, 'MARPOL Annex VI Reg. 6.4'),
      ('EE', 'gt_gte', 'eq', '400', 1, 'MARPOL Annex VI Reg. 6.4'),
      -- BWM: international, >= 400 GT, has ballast water tanks
      ('BWM', 'is_international_voyage', 'eq', 'true', 1, 'BWM Convention Reg. E-1'),
      ('BWM', 'gt_gte', 'eq', '400', 1, 'BWM Convention Reg. E-1'),
      ('BWM', 'has_ballast_water_tanks', 'eq', 'true', 1, 'BWM Convention Art. 3'),
      -- AFS: international >= 400 GT
      ('AFS', 'is_international_voyage', 'eq', 'true', 1, 'AFS Convention Annex 4 Reg. 2'),
      ('AFS', 'gt_gte', 'eq', '400', 1, 'AFS Convention Annex 4 Reg. 2'),
      -- ISM (SMC): Group 1 (cargo >= 500 GT) OR Group 2 (passenger > 12)
      ('SMC', 'is_international_voyage', 'eq', 'true', 1, 'SOLAS Ch. IX Reg. 2'),
      ('SMC', 'gt_gte', 'eq', '500', 1, 'SOLAS Ch. IX Reg. 2'),
      ('SMC', 'is_international_voyage', 'eq', 'true', 2, 'SOLAS Ch. IX Reg. 2'),
      ('SMC', 'max_passengers_gt', 'eq', '12', 2, 'SOLAS Ch. IX Reg. 2'),
      -- ISPS: Group 1 (cargo >= 500 GT) OR Group 2 (passenger > 12)
      ('ISPS', 'is_international_voyage', 'eq', 'true', 1, 'SOLAS Ch. XI-2 Reg. 2'),
      ('ISPS', 'gt_gte', 'eq', '500', 1, 'SOLAS Ch. XI-2 Reg. 2'),
      ('ISPS', 'is_international_voyage', 'eq', 'true', 2, 'SOLAS Ch. XI-2 Reg. 2'),
      ('ISPS', 'max_passengers_gt', 'eq', '12', 2, 'SOLAS Ch. XI-2 Reg. 2'),
      -- MLC 2006: international commercial >= 500 GT
      ('MLC', 'is_international_voyage', 'eq', 'true', 1, 'MLC 2006 Reg. 5.1.3'),
      ('MLC', 'is_commercial', 'eq', 'true', 1, 'MLC 2006 Art. II(4)'),
      ('MLC', 'gt_gte', 'eq', '500', 1, 'MLC 2006 Reg. 5.1.3');
  end if;

  -- Seed TOCA-01 checklist template (PR1A / PR1D Class Entry Survey)
  select id into v_toca_cat_id from core.survey_audit_catalog where code = 'OCC-TOCA' limit 1;
  if v_toca_cat_id is not null and not exists (select 1 from core.checklist_template where code = 'TOCA-01') then
    insert into core.checklist_template (code, survey_catalog_id, workflow_type_code, name, version, status, description)
    values ('TOCA-01', v_toca_cat_id, 'occasional_damage', 'Transfer of Class / Class Entry Survey Checklist (PR1A / PR1D)', '1.0', 'draft', 'Mandatory PR1A B.2.1 / PR1D B.2.1 hull, machinery, overdue/CoC, and plan verification checklist');

    insert into core.checklist_template_version (checklist_template_code, version_number, status, effective_from, change_summary)
    values ('TOCA-01', 1, 'draft', current_date, 'Initial published PR1A/PR1D class entry checklist')
    returning id into v_toca_ver_id;

    insert into core.checklist_section (template_version_id, code, section_number, title, description, sort_order)
    values (v_toca_ver_id, 'TOCA-HULL', '1', 'Hull Class Entry Examination (PR1A B.2.1.1 / PR1D B.2.1)', 'Hull structure, cargo/ballast spaces, and dry-docking verification', 10)
    returning id into v_sec_hull;

    insert into core.checklist_section (template_version_id, code, section_number, title, description, sort_order)
    values (v_toca_ver_id, 'TOCA-MACH', '2', 'Machinery & Electrical Examination (PR1A B.2.1.2 i-ix)', 'Main propulsion, auxiliaries, boilers, electrical, and automation verification', 20)
    returning id into v_sec_mach;

    insert into core.checklist_section (template_version_id, code, section_number, title, description, sort_order)
    values (v_toca_ver_id, 'TOCA-DOCS', '3', 'Records, Overdue Clearance, Conditions & Plans (PR1A A.1 / B.1)', 'Form L status, overdue/CoC verification, and Section C plans', 30)
    returning id into v_sec_docs;

    insert into core.checklist_item (section_id, code, item_number, content, reg_reference, is_mandatory, sort_order)
    values
      (v_sec_hull, 'TOCA-H1', 1, 'General examination of hull structure, weather deck, hatch covers, and closing appliances (Annual Hull scope).', 'IACS PR1A B.2.1.1', true, 10),
      (v_sec_hull, 'TOCA-H2', 2, 'Internal examination of representative ballast spaces and/or cargo spaces as required by vessel age band.', 'IACS PR1A B.2.1.1(ii-v)', true, 20),
      (v_sec_hull, 'TOCA-H3', 3, 'Confirm UTM / thickness measurements, dry-docking / underwater examination status and structural diminution allowances.', 'IACS PR1A B.2.1.1 / PR1D B.2.1', true, 30),
      (v_sec_mach, 'TOCA-M1', 1, 'General examination of main propulsion, auxiliary machinery, steering gear, bilge, and fire-fighting systems.', 'IACS PR1A B.2.1.2(i-iv)', true, 10),
      (v_sec_mach, 'TOCA-M2', 2, 'Verification of boilers, pressure vessels, electrical installations, insulation resistance, and UMS/automation alarms.', 'IACS PR1A B.2.1.2(v-ix)', true, 20),
      (v_sec_docs, 'TOCA-D1', 1, 'Verify Form L survey status, clearance of all overdue surveys/CoCs (by gaining <15y or losing >=15y), and carryover of not-yet-due CoCs.', 'IACS PR1A A.1.4.1 / A.1.5', true, 10),
      (v_sec_docs, 'TOCA-D2', 2, 'Verify required Section C plans / approved statutory manuals on board and Flag Administration 3-working-day notification.', 'IACS PR1A A.1.4.3 / B.1.1', true, 20);

    update core.checklist_template_version
       set status = 'published', published_at = now()
     where id = v_toca_ver_id;
    update core.checklist_template
       set status = 'published'
     where code = 'TOCA-01';
  end if;
end $$;


-- ============================================================================
-- ADR-0046 (PA-3): Plan Approval schema retention, audit events, ship scope map
-- ============================================================================
insert into audit_trail.table_retention_policy (schema_name, table_name, retention_class, description) values
  ('pa', 'ship_scope_map', 'RC-3', 'Ship type to plan approval matrix scope column mapping'),
  ('pa', 'project', 'RC-3', 'Plan approval projects'),
  ('pa', 'project_party', 'RC-3', 'Plan approval project external parties'),
  ('pa', 'construction_contract', 'RC-3', 'IACS PR 29 construction contracts for plan approval projects'),
  ('fleet', 'ship_additional_type', 'RC-3', 'Additional secondary IACS/MMS vessel types for multi-type ships'),
  ('pa', 'project_vessel', 'RC-3', 'Vessels linked to plan approval projects with PR 29 rules edition basis')
on conflict (schema_name, table_name) do update
  set retention_class = excluded.retention_class,
      description = excluded.description;

insert into audit_trail.event_type (code, description, regulated, reason_required, retention_class) values
  ('pa.project.created', 'Plan approval project created', true, false, 'RC-3'),
  ('pa.project.updated', 'Plan approval project updated', true, true, 'RC-3'),
  ('pa.project.status_changed', 'Plan approval project status changed', true, true, 'RC-3'),
  ('pa.project.party_updated', 'Plan approval project party added or removed', true, false, 'RC-3'),
  ('pa.contract.created', 'IACS PR 29 construction contract recorded for plan approval project', true, false, 'RC-3'),
  ('pa.contract.updated', 'IACS PR 29 construction contract updated', true, true, 'RC-3'),
  ('pa.project.vessel_updated', 'Plan approval project vessel added, updated, or deactivated', true, false, 'RC-3'),
  ('pa.discipline.created', 'Plan approval project discipline scope created', true, false, 'RC-3'),
  ('pa.discipline.assigned', 'Plan approval discipline team assigned (lead, reviewer, members)', true, true, 'RC-3'),
  ('pa.discipline.closed', 'Plan approval project discipline closed', true, true, 'RC-3')
on conflict (code) do update
  set description = excluded.description,
      regulated = excluded.regulated,
      reason_required = excluded.reason_required,
      retention_class = excluded.retention_class;

insert into pa.ship_scope_map (type_mms, section, col_code) values
  ('BC', 'plan_approval', 'BULK_OIL'),
  ('OT', 'plan_approval', 'BULK_OIL'),
  ('CT', 'plan_approval', 'CHEM_GAS'),
  ('GC', 'plan_approval', 'CHEM_GAS'),
  ('PS', 'plan_approval', 'PASSENGER'),
  ('PH', 'plan_approval', 'PASSENGER'),
  ('YT', 'plan_approval', 'YACHT'),
  ('OC', 'plan_approval', 'CONVENTIONAL'),
  ('PR', 'plan_approval', 'CONVENTIONAL'),
  ('CH', 'plan_approval', 'CONVENTIONAL'),
  ('MO', 'plan_approval', 'OFFSHORE')
on conflict (type_mms) do update
  set section = excluded.section,
      col_code = excluded.col_code;


-- ============================================================================
-- ADR-0046 (PA-4 / PA-5): Retention and audit events for project disciplines, documents, submissions
-- ============================================================================
insert into audit_trail.table_retention_policy (schema_name, table_name, retention_class, description) values
  ('pa', 'project_discipline', 'RC-3', 'Plan approval project disciplines and lead/reviewer assignments'),
  ('pa', 'project_discipline_member', 'RC-3', 'Plan approval discipline team participants and trainees'),
  ('pa', 'document', 'RC-3', 'Plan approval document register entries'),
  ('pa', 'submission', 'RC-3', 'Plan approval document transmittals / submissions'),
  ('pa', 'document_revision', 'RC-3', 'Plan approval document revisions linked to core document versions'),
  ('pa', 'revision_vessel', 'RC-3', 'Vessels covered by a plan approval document revision')
on conflict (schema_name, table_name) do update
  set retention_class = excluded.retention_class,
      description = excluded.description;

insert into audit_trail.event_type (code, description, regulated, reason_required, retention_class) values
  ('pa.document.registered', 'Plan approval document registered', true, false, 'RC-3'),
  ('pa.document.updated', 'Plan approval document metadata updated', true, true, 'RC-3'),
  ('pa.document.cancelled', 'Plan approval document cancelled', true, true, 'RC-3'),
  ('pa.submission.submitted', 'Plan approval submission submitted for review', true, false, 'RC-3'),
  ('pa.submission.acknowledged', 'Plan approval submission acknowledged by PAC', true, false, 'RC-3'),
  ('pa.revision.vessels_changed', 'Plan approval revision vessel scope changed', true, true, 'RC-3'),
  ('pa.revision.withdrawn', 'Plan approval document revision withdrawn', true, true, 'RC-3')
on conflict (code) do update
  set description = excluded.description,
      regulated = excluded.regulated,
      reason_required = excluded.reason_required,
      retention_class = excluded.retention_class;


-- ============================================================================
-- ADR-0046 (PA-6 / PA-7): Retention and audit events for comments, consultations, letters
-- ============================================================================
insert into audit_trail.table_retention_policy (schema_name, table_name, retention_class, description) values
  ('pa', 'comment', 'RC-3', 'Plan approval technical review comments'),
  ('pa', 'comment_response', 'RC-3', 'Applicant and internal responses to plan approval comments'),
  ('pa', 'consultation', 'RC-3', 'Cross-discipline plan approval consultation requests and answers'),
  ('pa', 'letter', 'RC-3', 'Formal plan approval letters and determinations'),
  ('pa', 'letter_item', 'RC-3', 'Individual document revision determinations in a plan approval letter'),
  ('pa', 'item_vessel', 'RC-3', 'Vessel scope for each plan approval letter item')
on conflict (schema_name, table_name) do update
  set retention_class = excluded.retention_class,
      description = excluded.description;

insert into audit_trail.event_type (code, description, regulated, reason_required, retention_class) values
  ('pa.comment.created', 'Plan approval review comment raised', true, false, 'RC-3'),
  ('pa.comment.responded', 'Plan approval review comment responded to', true, false, 'RC-3'),
  ('pa.comment.closed', 'Plan approval review comment closed or carried to survey', true, true, 'RC-3'),
  ('pa.consultation.requested', 'Cross-discipline plan approval consultation requested', true, false, 'RC-3'),
  ('pa.consultation.completed', 'Cross-discipline plan approval consultation completed', true, false, 'RC-3'),
  ('pa.consultation.cancelled', 'Cross-discipline plan approval consultation cancelled', true, true, 'RC-3'),
  ('pa.letter.created', 'Plan approval letter draft created', true, false, 'RC-3'),
  ('pa.letter.issued', 'Formal plan approval letter issued', true, true, 'RC-3')
on conflict (code) do update
  set description = excluded.description,
      regulated = excluded.regulated,
      reason_required = excluded.reason_required,
      retention_class = excluded.retention_class;


-- ============================================================================
-- ADR-0046 (PA-8): Retention and audit events for survey attention handover
-- ============================================================================
insert into audit_trail.table_retention_policy (schema_name, table_name, retention_class, description) values
  ('pa', 'survey_attention_verification', 'RC-3', 'Surveyor onboard verification of plan approval survey-attention conditions')
on conflict (schema_name, table_name) do update
  set retention_class = excluded.retention_class,
      description = excluded.description;

insert into audit_trail.event_type (code, description, regulated, reason_required, retention_class) values
  ('pa.survey_attention.verified', 'Plan approval survey attention condition verified or waived by surveyor', true, true, 'RC-3')
on conflict (code) do update
  set description = excluded.description,
      regulated = excluded.regulated,
      reason_required = excluded.reason_required,
      retention_class = excluded.retention_class;
