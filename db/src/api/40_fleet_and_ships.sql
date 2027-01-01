
create view api.ships
with (security_invoker = true)
as
select
  s.id,
  s.imo_number,
  s.name,
  s.type_iacs,
  s.type_mms,
  s.type_other,
  s.flag_code,
  s.gross_tonnage,
  s.build_year,
  s.status,
  private.mts_unit_for_office(s.responsible_office_unit_id) as responsible_mts_unit_id,
  s.responsible_office_unit_id,
  s.created_at,
  s.updated_at,
  s.class_number,
  s.previous_names,
  s.build_date,
  s.commissioning_date,
  s.keel_laid_date,
  s.contract_date,
  s.class_entry_date,
  s.administration_type,
  s.classed_by,
  s.previous_society,
  s.port_of_registry,
  s.date_of_registry,
  s.registry_number,
  s.call_sign,
  s.official_number,
  s.signal_letter,
  s.mmsi_number,
  s.class_status,
  s.dual_class,
  s.net_tons,
  s.national_tons,
  s.deadweight,
  s.light_ship,
  s.ballast_capacity,
  s.equipment_number,
  s.length,
  s.length_oa,
  s.length_bp,
  s.moulded_depth,
  s.moulded_breadth,
  s.moulded_draft,
  s.design_draft,
  sb.template_id as breakdown_template_id,
  s.is_active,
  private.org_unit_name(private.mts_unit_for_office(s.responsible_office_unit_id)) as responsible_mts_unit_name,
  private.org_unit_name(s.responsible_office_unit_id) as responsible_office_unit_name,
  f.fullname as flag_name,
  vt.name as type_iacs_name,
  vtm.name as type_mms_name,
  admin_type.name as administration_type_name,
  cb.name as classed_by_name,
  ps.name as previous_society_name,
  dc.name as dual_class_name,
  cs.name as class_status_name,
  ss.name as ship_status_name,
  bt.name as breakdown_template_name,
  private.compose_ship_class_string(s.id) as composed_class_string,
  s.delivery_date,
  s.is_international_voyage,
  s.is_commercial,
  s.is_inland_waterway,
  s.max_passengers,
  s.certified_persons_count,
  s.has_ballast_water_tanks,
  s.propulsion_power_kw,
  s.row_version,
  s.is_self_propelled,
  s.builder_org_id,
  b.name as builder_name,
  s.yard_hull_no,
  s.imo_exemption_code,
  s.imo_exemption_note,
  private.ship_identity_label(s.id) as identity_label,
  private.ship_all_types_iacs(s.id) as all_types_iacs,
  private.ship_all_types_mms(s.id) as all_types_mms
from fleet.ship s
left join party.organization b on b.id = s.builder_org_id
left join core.flag f on f.code = s.flag_code
left join core.vessel_type_iacs vt on vt.code = s.type_iacs
left join core.vessel_type_mms vtm on vtm.code = s.type_mms
left join core.administration_type admin_type on admin_type.code = s.administration_type
left join core.classification_society cb on cb.code = s.classed_by
left join core.classification_society ps on ps.code = s.previous_society
left join core.classification_society dc on dc.code = s.dual_class
left join core.class_status cs on cs.code = s.class_status
left join core.ship_status ss on ss.code = s.status
left join fleet.ship_breakdown sb on sb.ship_id = s.id
left join core.breakdown_template bt on bt.id = sb.template_id;

create view api.ship_additional_types
with (security_invoker = true)
as
select
  sat.id,
  sat.ship_id,
  sat.type_iacs,
  vt.name as type_iacs_name,
  sat.type_mms,
  vtm.name as type_mms_name,
  sat.created_at,
  sat.created_by,
  sat.updated_at
from fleet.ship_additional_type sat
join core.vessel_type_iacs vt on vt.code = sat.type_iacs
join core.vessel_type_mms vtm on vtm.code = sat.type_mms;

grant select on api.ship_additional_types to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.ship_parties
with (security_invoker = true)
as
select
  sp.id,
  sp.ship_id,
  sp.org_id,
  o.name as org_name,
  o.org_type,
  sp.party_role,
  sp.valid,
  (sp.valid @> now()) as is_current,
  sp.created_at,
  sp.updated_at
from fleet.ship_party sp
join party.organization o on o.id = sp.org_id;

create view api.ship_class_notations
with (security_invoker = true)
as
select
  scn.id,
  scn.ship_id,
  scn.notation_id,
  cn.notation_code,
  cn.notation_symbol,
  cn.notation_name,
  cn.group_id,
  ng.group_code,
  ng.group_name,
  ng.display_order as group_display_order,
  cn.is_parameterized,
  cn.parameter_template,
  cn.supports_construction_mark,
  scn.construction_mark,
  scn.status,
  case
    when scn.status = 'active' and coalesce(cs.suspends_notations, false) then 'suspended_by_class'
    else scn.status
  end as effective_status,
  scn.display_order,
  scn.assigned_date,
  scn.effective_date,
  scn.expiry_date,
  scn.parameter_values,
  private.render_notation_token(
    cn.notation_code,
    cn.notation_symbol,
    cn.is_parameterized,
    cn.parameter_template,
    scn.parameter_values,
    scn.construction_mark
  ) as resolved_notation,
  scn.approved_by,
  private.staff_display_name(scn.approved_by) as approved_by_name,
  scn.approval_reference,
  scn.survey_request_id,
  scn.job_id,
  scn.remarks,
  scn.is_current,
  scn.row_version,
  scn.created_by,
  private.staff_display_name(scn.created_by) as created_by_name,
  scn.created_at,
  scn.updated_at
from fleet.ship_class_notation scn
join fleet.ship s on s.id = scn.ship_id
join core.class_notation cn on cn.id = scn.notation_id
join core.notation_group ng on ng.id = cn.group_id
left join core.class_status cs on cs.code = s.class_status;

-- Phase 5: Redacted public notation events view (omits internal_note; safe for ext_user)
create view api.ship_class_notation_public_events
with (security_invoker = true)
as
select
  e.id,
  e.ship_class_notation_id,
  e.ship_id,
  cn.notation_code,
  cn.notation_name,
  e.event_type,
  e.from_status,
  e.to_status,
  e.effective_date,
  e.reason_code,
  r.label as reason_label,
  e.reason_text,
  e.parameter_values_before,
  e.parameter_values_after,
  e.approval_reference,
  e.occurred_at
from fleet.ship_class_notation_event e
join fleet.ship_class_notation scn on scn.id = e.ship_class_notation_id
join core.class_notation cn on cn.id = scn.notation_id
left join core.notation_status_reason r on r.code = e.reason_code;

grant select on api.ship_class_notation_public_events to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.ship_certificates
with (security_invoker = true)
as
select
  c.id,
  c.certificate_no,
  c.version,
  c.ship_id,
  c.org_id,
  c.certificate_template_code,
  c.status,
  cs.name as status_name,
  c.remarks,
  c.issuing_society_code,
  c.cert_code,
  c.validity_type,
  c.category,
  c.internal_category,
  c.description,
  c.issue_date,
  c.expiry_date,
  c.extended_date,
  c.doc_administration,
  c.class_notation_text,
  c.notation_reissue_required,
  c.utn,
  c.place_of_issue,
  c.form_data,
  c.pdf_sha256,
  c.signed_at,
  c.signer_subject,
  c.signature_level,
  c.cert_document_id,
  c.draft_document_id,
  c.document_outcome_code,
  c.flag_code_at_issuance,
  coalesce(ct.endorsement_profile, 'none') as endorsement_profile,
  coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', ce.id,
      'endorsementKind', ce.endorsement_kind,
      'anniversaryIndex', ce.anniversary_index,
      'surveyAuditId', ce.survey_audit_id,
      'endorsedDate', ce.endorsed_date,
      'placeEndorsed', ce.place_endorsed,
      'jobId', ce.job_id,
      'jobReportId', ce.job_report_id,
      'remarks', ce.remarks
    ) order by ce.anniversary_index nulls last, ce.endorsed_date, ce.id)
    from fleet.certificate_endorsement ce
    where ce.certificate_id = c.id
  ), '[]'::jsonb) as endorsements,
  c.is_active,
  c.created_at,
  c.updated_at
from fleet.certificate c
left join core.certificate_status cs on cs.code = c.status
left join core.certificate_type ct on ct.code = c.cert_code;

create view api.ship_survey_audits
with (security_invoker = true)
as
select
  sa.id,
  sa.ship_id,
  sa.org_id,
  sa.certificate_type_code,
  sa.certificate_id,
  sa.survey_catalog_id,
  sa.ship_class_notation_id,
  sa.survey_cycle_id,
  sa.obligation_kind,
  sa.cycle_anniversary_index,
  sac.code as survey_catalog_code,
  sac.name as survey_catalog_name,
  sac.item_kind,
  sa.description,
  sa.last_held_date,
  sa.place_held,
  sa.completed_for_cycle,
  sa.commenced_date,
  sa.commenced_job_id,
  sa.last_completed_job_id,
  sa.due_date,
  sa.postponement_date,
  sa.extension_until,
  sa.extension_basis,
  sa.extension_document_id,
  sa.satisfied_by_survey_audit_id,
  sa.schedule_status,
  sas.name as schedule_status_name,
  sa.window_from,
  sa.window_to,
  sa.fee,
  sa.is_ordered,
  sa.is_active,
  sa.created_at,
  sa.updated_at,
  sac.is_periodical as survey_catalog_is_periodical,
  case
    when sa.is_active is not true then 'inactive'
    when sa.completed_for_cycle is true then 'completed'
    when sa.satisfied_by_survey_audit_id is not null then 'waived'
    when sa.commenced_date is not null and (sa.last_held_date is null or sa.commenced_date > sa.last_held_date) then 'in_progress'
    when coalesce(sa.extension_until, sa.postponement_date) is not null
         and current_date <= coalesce(sa.extension_until, sa.postponement_date)
         and coalesce(sa.window_to, sa.due_date) is not null
         and current_date > coalesce(sa.window_to, sa.due_date) then 'extended'
    when coalesce(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) is not null
         and current_date > coalesce(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) then 'overdue'
    when sa.due_date is not null and current_date >= sa.due_date then 'due'
    when sa.window_from is not null and current_date >= sa.window_from then 'in_window'
    else 'not_due'
  end as derived_status
from fleet.survey_audit sa
left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
left join core.survey_audit_status sas on sas.code = sa.schedule_status;

create view api.survey_schedule
with (security_invoker = true)
as
select
  sa.id,
  sa.ship_id,
  s.name as ship_name,
  s.imo_number,
  s.flag_code,
  coalesce(fl.is_hssc, false) as flag_is_hssc,
  coalesce(fl.amend_expiry_on_advance, false) as flag_amend_expiry_on_advance,
  sa.org_id,
  sa.certificate_id,
  sa.certificate_type_code,
  c.expiry_date as certificate_expiry_date,
  sa.survey_catalog_id,
  sac.code as survey_catalog_code,
  sac.name as survey_catalog_name,
  sac.hssc_resolution,
  sa.survey_cycle_id,
  sc.cycle_kind,
  sc.anniversary_month,
  sc.anniversary_day,
  sc.cycle_start_date,
  sc.cycle_expiry_date,
  sc.harmonised_with_id,
  coalesce(sc.is_provisional, false) as cycle_is_provisional,
  sa.obligation_kind,
  sa.cycle_anniversary_index,
  sa.description,
  sa.last_held_date,
  sa.place_held,
  sa.completed_for_cycle,
  sa.commenced_date,
  sa.due_date,
  sa.window_from,
  sa.window_to,
  sa.extension_until,
  sa.extension_basis,
  sa.extension_document_id,
  sa.postponement_date,
  sa.satisfied_by_survey_audit_id,
  sa.is_ordered,
  sa.is_active,
  case
    when sa.is_active is not true then 'inactive'
    when sa.completed_for_cycle is true then 'completed'
    when sa.satisfied_by_survey_audit_id is not null then 'waived'
    when sa.commenced_date is not null and (sa.last_held_date is null or sa.commenced_date > sa.last_held_date) then 'in_progress'
    when coalesce(sc.is_provisional, false) is true then 'provisional'
    when coalesce(sa.extension_until, sa.postponement_date) is not null
         and current_date <= coalesce(sa.extension_until, sa.postponement_date)
         and coalesce(sa.window_to, sa.due_date) is not null
         and current_date > coalesce(sa.window_to, sa.due_date) then 'extended'
    when coalesce(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) is not null
         and current_date > coalesce(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) then 'overdue'
    when sa.due_date is not null and current_date >= sa.due_date then 'due'
    when sa.window_from is not null and current_date >= sa.window_from then 'in_window'
    else 'not_due'
  end as derived_status,
  case
    when coalesce(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) is not null
      then (coalesce(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) - current_date)::integer
    else null
  end as days_to_window_end,
  case
    when c.id is null then null
    when c.expiry_date is not null and current_date > coalesce(c.extended_date, c.expiry_date) then 'expired'
    when coalesce(sc.is_provisional, false) is true then 'provisional'
    when sa.is_active is true
         and sa.completed_for_cycle is not true
         and sa.satisfied_by_survey_audit_id is null
         and coalesce(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) is not null
         and current_date > coalesce(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) then 'invalid_overdue'
    else 'valid'
  end as certificate_validity_status
from fleet.survey_audit sa
left join fleet.ship s on s.id = sa.ship_id
left join core.flag fl on fl.code = s.flag_code
left join fleet.certificate c on c.id = sa.certificate_id
left join fleet.survey_cycle sc on sc.id = sa.survey_cycle_id
left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id;

create view api.ship_survey_cycles
with (security_invoker = true)
as
select
  sc.id,
  sc.ship_id,
  sc.cycle_kind,
  sc.certificate_id,
  sc.anniversary_month,
  sc.anniversary_day,
  sc.cycle_start_date,
  sc.cycle_expiry_date,
  sc.harmonised_with_id,
  sc.status,
  sc.is_provisional,
  sc.supersedes_id,
  sc.basis_note,
  sc.created_at,
  sc.updated_at
from fleet.survey_cycle sc;

create view api.ship_survey_schedule_events
with (security_invoker = true)
as
select
  e.id,
  e.ship_id,
  e.survey_cycle_id,
  e.survey_audit_id,
  e.event_type,
  e.legal_basis,
  e.before_values,
  e.after_values,
  e.job_id,
  e.job_report_id,
  e.authorisation_document_id,
  e.actor_id,
  e.occurred_at
from fleet.survey_schedule_event e;

-- Unified overdue & suspension review worklist (D3: human decision in v1, no auto-suspension).
create view api.survey_overdue_worklist
with (security_invoker = true)
as
select
  ss.id as survey_audit_id,
  ss.ship_id,
  ss.ship_name,
  ss.imo_number,
  ss.flag_code,
  ss.flag_is_hssc,
  s.responsible_office_unit_id,
  ss.certificate_id,
  ss.certificate_type_code,
  ss.survey_catalog_id,
  ss.survey_catalog_code,
  ss.survey_catalog_name,
  ss.cycle_kind,
  ss.obligation_kind,
  ss.description,
  ss.due_date,
  ss.window_from,
  ss.window_to,
  ss.extension_until,
  ss.postponement_date,
  ss.derived_status,
  (-ss.days_to_window_end)::integer as overdue_days,
  ss.certificate_validity_status,
  case
    when ss.cycle_kind = 'class' then 'class_suspension_review'
    when ss.cycle_kind in ('ism', 'isps', 'mlc') then 'audit_overdue_review'
    else 'flag_notification_invalid_cert'
  end as recommended_action
from api.survey_schedule ss
join fleet.ship s on s.id = ss.ship_id
where ss.derived_status = 'overdue'
  and ss.cycle_is_provisional is false;

create view api.ship_finding_comments
with (security_invoker = true)
as
select
  fc.id,
  fc.ship_id,
  fc.org_id,
  fc.finding_type,
  ft.name as finding_type_name,
  fc.is_private,
  fc.date_issued,
  fc.place_issued,
  fc.due_date,
  fc.status,
  fs.name as status_name,
  fc.postponed_due_date,
  fc.mms_reference,
  fc.subject,
  fc.body,
  fc.ship_breakdown_node_id,
  private.ship_breakdown_path(fc.ship_breakdown_node_id) as ship_breakdown_node_path,
  fc.is_active,
  fc.created_at,
  fc.updated_at,
  fc.severity,
  fc.regulatory_reference,
  fc.flag_concurrence_doc_id,
  fc.risk_mitigation
from fleet.finding_comment fc
left join core.finding_type ft on ft.code = fc.finding_type
left join core.finding_status fs on fs.code = fc.status;

create view api.ship_breakdowns
with (security_invoker = true)
as
select
  sb.id,
  sb.ship_id,
  sb.template_id,
  bt.code as template_code,
  bt.name as template_name,
  bt.version as template_version,
  sb.instantiated_at,
  private.staff_display_name(sb.instantiated_by) as instantiated_by_name,
  sb.created_at,
  sb.updated_at,
  sb.row_version
from fleet.ship_breakdown sb
left join core.breakdown_template bt on bt.id = sb.template_id;

create view api.ship_breakdown_nodes
with (security_invoker = true)
as
select
  sbn.id,
  sbn.ship_breakdown_id,
  sbn.ship_id,
  sbn.parent_node_id,
  sbn.template_node_id,
  sbn.node_kind,
  sbn.space_type,
  sbn.equipment_type,
  sbn.code,
  sbn.instance_no,
  sbn.name,
  sbn.description,
  sbn.depth,
  sbn.sort_order,
  sbn.status,
  sbn.installed_date,
  sbn.removed_date,
  sbn.replaces_node_id,
  sbn.is_from_template,
  sbn.is_modified,
  sbn.metadata,
  sbn.created_at,
  sbn.updated_at,
  sbn.row_version
from fleet.ship_breakdown_node sbn;

create view api.ship_breakdown_node_particulars
with (security_invoker = true)
as
select
  sbnp.id,
  sbnp.ship_breakdown_node_id,
  sbn.ship_breakdown_id,
  sbn.ship_id,
  sbnp.template_particular_id,
  sbnp.attr_key,
  sbnp.attr_title,
  sbnp.attr_value,
  sbnp.selection_options,
  sbnp.data_type,
  sbnp.unit,
  sbnp.is_internal,
  sbnp.is_modified,
  sbnp.sort_order,
  sbnp.created_at,
  sbnp.updated_at,
  sbnp.row_version
from fleet.ship_breakdown_node_particular sbnp
join fleet.ship_breakdown_node sbn on sbn.id = sbnp.ship_breakdown_node_id;

create function api.ship_detail(p_ship_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select case
    when exists (select 1 from api.ships s where s.id = p_ship_id) then
      jsonb_build_object(
        'ship', (select to_jsonb(s) from api.ships s where s.id = p_ship_id),
        'additionalTypes', coalesce((
          select jsonb_agg(to_jsonb(at) order by at.type_iacs, at.type_mms, at.created_at)
          from api.ship_additional_types at
          where at.ship_id = p_ship_id
        ), '[]'::jsonb),
        'parties', coalesce((
          select jsonb_agg(to_jsonb(p) order by p.party_role)
          from api.ship_parties p
          where p.ship_id = p_ship_id
        ), '[]'::jsonb),
        'composedClassString', private.compose_ship_class_string(p_ship_id),
        'notationAdvisories', private.ship_notation_advisories(p_ship_id),
        'notations', coalesce((
          select jsonb_agg(to_jsonb(n) order by n.group_display_order, n.display_order, n.notation_code)
          from api.ship_class_notations n
          where n.ship_id = p_ship_id
        ), '[]'::jsonb),
        'notationEvents', coalesce((
          select jsonb_agg(to_jsonb(e) order by e.occurred_at desc)
          from api.ship_class_notation_public_events e
          where e.ship_id = p_ship_id
        ), '[]'::jsonb),
        'certificates', coalesce((
          select jsonb_agg(to_jsonb(c) order by c.expiry_date)
          from api.ship_certificates c
          where c.ship_id = p_ship_id
        ), '[]'::jsonb),
        'surveyAudits', coalesce((
          select jsonb_agg(to_jsonb(a) order by a.due_date)
          from api.ship_survey_audits a
          where a.ship_id = p_ship_id
        ), '[]'::jsonb),
        'findings', coalesce((
          select jsonb_agg(to_jsonb(f) order by f.date_issued desc)
          from api.ship_finding_comments f
          where f.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdownSummary', (
          select jsonb_build_object(
            'id', b.id,
            'templateId', b.template_id,
            'templateCode', b.template_code,
            'templateName', b.template_name,
            'templateVersion', b.template_version,
            'instantiatedAt', b.instantiated_at,
            'instantiatedByName', b.instantiated_by_name,
            'rowVersion', b.row_version,
            'activeNodeCount', (
              select count(*)::integer
              from fleet.ship_breakdown_node n
              where n.ship_breakdown_id = b.id and n.status = 'active'
            ),
            'removedNodeCount', (
              select count(*)::integer
              from fleet.ship_breakdown_node n
              where n.ship_breakdown_id = b.id and n.status = 'removed'
            ),
            'dueSurveyItemCount', (
              select count(*)::integer
              from fleet.ship_breakdown_survey_item si
              where si.ship_id = b.ship_id
                and si.status = 'active'
                and coalesce(si.postponed_to, si.next_due_date) <= (current_date + interval '180 days')::date
            )
          )
          from api.ship_breakdowns b
          where b.ship_id = p_ship_id
          limit 1
        ),
        'espAdvisories', private.ship_esp_advisories(p_ship_id),
        'surveyRequests', coalesce((
          select jsonb_agg(to_jsonb(r) order by r.created_at desc)
          from api.survey_requests r
          where r.ship_id = p_ship_id
        ), '[]'::jsonb)
      )
    else null
  end;
$$;

grant execute on function api.ship_detail(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

revoke execute on function api.ship_detail(uuid) from public;

create view api.flags
with (security_invoker = true)
as
select code, name, fullname
  from core.flag
 where is_active is true
 order by fullname, code;

create view api.vessel_types_iacs
with (security_invoker = true)
as
select code, name
  from core.vessel_type_iacs
 order by code;

create view api.vessel_types_mms
with (security_invoker = true)
as
select code, name
  from core.vessel_type_mms
 order by code;

create view api.ship_statuses
with (security_invoker = true)
as
select code, name
  from core.ship_status
 order by code;

create view api.administration_types
with (security_invoker = true)
as
select code, name
  from core.administration_type
 order by code;

create view api.class_statuses
with (security_invoker = true)
as
select code, name, suspends_notations
  from core.class_status
 order by code;

grant select on api.flags to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.vessel_types_iacs to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.vessel_types_mms to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.ship_statuses to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.administration_types to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.class_statuses to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.ship_create(
  p_imo_number text default null,
  p_name text default null,
  p_flag_code text default null,
  p_type_iacs text default null,
  p_type_mms text default null,
  p_type_other text default null,
  p_status text default 'in_service',
  p_administration_type text default 'C',
  p_classed_by text default null,
  p_previous_society text default null,
  p_dual_class text default null,
  p_class_status text default null,
  p_class_entry_date date default null,
  p_previous_names text default null,
  p_gross_tonnage numeric default null,
  p_net_tons numeric default null,
  p_national_tons numeric default null,
  p_deadweight integer default null,
  p_light_ship numeric default null,
  p_ballast_capacity numeric default null,
  p_equipment_number integer default null,
  p_length numeric default null,
  p_length_oa numeric default null,
  p_length_bp numeric default null,
  p_moulded_breadth numeric default null,
  p_moulded_depth numeric default null,
  p_moulded_draft numeric default null,
  p_design_draft numeric default null,
  p_build_year integer default null,
  p_build_date date default null,
  p_contract_date date default null,
  p_keel_laid_date date default null,
  p_commissioning_date date default null,
  p_port_of_registry text default null,
  p_date_of_registry date default null,
  p_registry_number text default null,
  p_official_number text default null,
  p_call_sign text default null,
  p_signal_letter text default null,
  p_mmsi_number text default null,
  p_parties jsonb default '[]'::jsonb,
  p_responsible_office_unit_id uuid default null,
  p_builder_org_id uuid default null,
  p_yard_hull_no text default null,
  p_imo_exemption_code text default null,
  p_imo_exemption_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_imo text := nullif(btrim(coalesce(p_imo_number, '')), '');
  v_name text := btrim(coalesce(p_name, ''));
  v_previous_names text := left(nullif(btrim(p_previous_names), ''), 500);
  v_flag text := nullif(upper(btrim(coalesce(p_flag_code, ''))), '');
  v_type_iacs text := nullif(upper(btrim(coalesce(p_type_iacs, ''))), '');
  v_type_mms text := nullif(upper(btrim(coalesce(p_type_mms, ''))), '');
  v_yard_hull_no text := nullif(btrim(coalesce(p_yard_hull_no, '')), '');
  v_imo_exemption_code text := nullif(lower(btrim(coalesce(p_imo_exemption_code, ''))), '');
  v_imo_exemption_note text := nullif(btrim(coalesce(p_imo_exemption_note, '')), '');
  v_type_other text := left(nullif(btrim(p_type_other), ''), 50);
  v_status text := coalesce(nullif(lower(btrim(p_status)), ''), 'in_service');
  v_admin_type text := coalesce(nullif(upper(btrim(p_administration_type)), ''), 'C');
  v_classed_by text := nullif(upper(btrim(p_classed_by)), '');
  v_previous_society text := nullif(upper(btrim(p_previous_society)), '');
  v_dual_class text := nullif(upper(btrim(p_dual_class)), '');
  v_class_status text := nullif(upper(btrim(p_class_status)), '');
  v_port text := left(nullif(btrim(p_port_of_registry), ''), 50);
  v_registry_number text := left(nullif(upper(btrim(p_registry_number)), ''), 20);
  v_official_number text := left(nullif(upper(btrim(p_official_number)), ''), 10);
  v_call_sign text := left(nullif(upper(btrim(p_call_sign)), ''), 10);
  v_signal_letter text := left(nullif(upper(btrim(p_signal_letter)), ''), 10);
  v_mmsi text := left(nullif(btrim(p_mmsi_number), ''), 10);
  v_parties jsonb := coalesce(p_parties, '[]'::jsonb);
  v_responsible_office_unit_id uuid := p_responsible_office_unit_id;
  v_party jsonb;
  v_party_org_text text;
  v_party_org_id uuid;
  v_party_role text;
begin
  if v_status = 'under_construction' then
    if v_role not in ('int_coordinator', 'int_manager') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    perform private.assert_not_break_glass('fleet.ship.newbuilding.register');
    perform private.assert_authority('fleet.ship.newbuilding.register');
  else
    if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    perform private.assert_not_break_glass('fleet.ship.create');
    perform private.assert_authority('fleet.ship.create');
  end if;

  if v_name = '' then
    raise exception 'ship_name_required' using errcode = '22023';
  end if;
  if v_type_iacs is null then
    raise exception 'vessel_type_iacs_required' using errcode = '22023';
  end if;
  if v_type_mms is null then
    raise exception 'vessel_type_mms_required' using errcode = '22023';
  end if;
  if v_flag is null and v_status <> 'under_construction' then
    raise exception 'flag_required_for_status' using errcode = '22023';
  end if;
  if v_imo is not null and not private.is_valid_imo_number(v_imo) then
    raise exception 'invalid_imo_number' using errcode = '22023';
  end if;
  if v_imo is not null and exists (select 1 from fleet.ship where imo_number = v_imo) then
    raise exception 'imo_number_already_exists' using errcode = '23505';
  end if;
  if v_imo is not null and v_imo_exemption_code is not null then
    raise exception 'imo_exemption_mutually_exclusive' using errcode = '22023';
  end if;
  if v_imo is null and v_status <> 'under_construction' and v_imo_exemption_code is null then
    raise exception 'imo_or_exemption_required' using errcode = '22023';
  end if;
  if v_imo_exemption_code is not null and v_imo_exemption_code not in (
    'below_scheme_tonnage', 'no_mechanical_propulsion', 'pleasure_yacht_not_trading', 'other'
  ) then
    raise exception 'invalid_imo_exemption_code' using errcode = '22023';
  end if;
  if v_imo_exemption_code = 'other' and length(coalesce(v_imo_exemption_note, '')) < 3 then
    raise exception 'imo_exemption_note_required' using errcode = '22023';
  end if;
  if (p_builder_org_id is null) <> (v_yard_hull_no is null) then
    raise exception 'yard_identity_incomplete' using errcode = '22023';
  end if;
  if p_builder_org_id is not null then
    if not exists (select 1 from party.organization where id = p_builder_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
    if length(v_yard_hull_no) > 30 then
      raise exception 'invalid_yard_hull_no' using errcode = '22023';
    end if;
    if exists (select 1 from fleet.ship where builder_org_id = p_builder_org_id and yard_hull_no = v_yard_hull_no) then
      raise exception 'yard_identity_conflict' using errcode = '23505';
    end if;
  end if;
  if v_imo is null and v_yard_hull_no is null and v_official_number is null and v_registry_number is null then
    raise exception 'ship_identity_required' using errcode = '22023';
  end if;

  if v_flag is not null and not exists (select 1 from core.flag where code = v_flag and is_active is true) then
    raise exception 'flag_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.ship_status where code = v_status) then
    raise exception 'ship_status_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.administration_type where code = v_admin_type) then
    raise exception 'administration_type_not_found' using errcode = 'P0002';
  end if;

  if v_classed_by is not null and not exists (select 1 from core.classification_society where code = v_classed_by) then
    raise exception 'classification_society_not_found' using errcode = 'P0002';
  end if;
  if v_classed_by = private.own_society_code() then
    raise exception 'rina_class_requires_admission: direct RINA class assignment requires an approved Class Admission decision'
      using errcode = '42501';
  end if;
  if v_previous_society is not null and not exists (select 1 from core.classification_society where code = v_previous_society) then
    raise exception 'previous_society_not_found' using errcode = 'P0002';
  end if;
  if v_dual_class is not null and not exists (select 1 from core.classification_society where code = v_dual_class) then
    raise exception 'dual_class_society_not_found' using errcode = 'P0002';
  end if;
  if v_class_status is not null and not exists (select 1 from core.class_status where code = v_class_status) then
    raise exception 'class_status_not_found' using errcode = 'P0002';
  end if;

  if p_gross_tonnage is not null and p_gross_tonnage <= 0 then
    raise exception 'invalid_gross_tonnage' using errcode = '22023';
  end if;
  if p_deadweight is not null and p_deadweight <= 0 then
    raise exception 'invalid_deadweight' using errcode = '22023';
  end if;
  if p_build_year is not null and (p_build_year < 1900 or p_build_year > 2100) then
    raise exception 'invalid_build_year' using errcode = '22023';
  end if;
  if (p_net_tons is not null and p_net_tons < 0)
     or (p_national_tons is not null and p_national_tons < 0)
     or (p_light_ship is not null and p_light_ship < 0)
     or (p_ballast_capacity is not null and p_ballast_capacity < 0)
     or (p_equipment_number is not null and p_equipment_number < 0)
     or (p_length is not null and p_length < 0)
     or (p_length_oa is not null and p_length_oa < 0)
     or (p_length_bp is not null and p_length_bp < 0)
     or (p_moulded_breadth is not null and p_moulded_breadth < 0)
     or (p_moulded_depth is not null and p_moulded_depth < 0)
     or (p_moulded_draft is not null and p_moulded_draft < 0)
     or (p_design_draft is not null and p_design_draft < 0) then
    raise exception 'invalid_ship_particular' using errcode = '22023';
  end if;

  if jsonb_typeof(v_parties) <> 'array' then
    raise exception 'invalid_parties_payload' using errcode = '22023';
  end if;

  if v_responsible_office_unit_id is null then
    select o.responsible_office_unit_id
      into v_responsible_office_unit_id
      from jsonb_array_elements(v_parties) with ordinality as elem(val, idx)
      join party.organization o
        on o.id::text = lower(nullif(btrim(coalesce(elem.val ->> 'org_id', '')), ''))
       and o.status = 'active'
      join core.org_unit u
        on u.id = o.responsible_office_unit_id
       and u.unit_type in ('station', 'regional_office')
       and u.active is true
     where jsonb_typeof(elem.val) = 'object'
     order by case coalesce(nullif(lower(btrim(elem.val ->> 'party_role')), ''), 'registered_owner')
       when 'doc_company' then 1
       when 'ism_manager' then 2
       when 'registered_owner' then 3
       else 4
     end, elem.idx
     limit 1;
  end if;

  if v_responsible_office_unit_id is not null
     and not exists (
       select 1 from core.org_unit
        where id = v_responsible_office_unit_id
          and unit_type in ('station', 'regional_office')
          and active is true
     ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;
  if v_role <> 'int_sysadmin' then
    if v_responsible_office_unit_id is not null then
      if not exists (
        select 1
        from iam.role_assignment a
        where a.user_id = private.uid()
          and a.db_role = v_role
          and a.revoked_at is null
          and a.valid @> now()
          and (
            a.scope_type = 'global'
            or v_responsible_office_unit_id = a.scope_unit_id
            or v_responsible_office_unit_id in (
              select d.id
              from core.org_unit_descendants(array[a.scope_unit_id]) d
            )
            or exists (
              select 1
              from core.org_unit_coverage c
              where c.unit_id = a.scope_unit_id
                and c.valid @> now()
                and v_responsible_office_unit_id in (
                  select d.id
                  from core.org_unit_descendants(array[c.covered_unit_id]) d
                )
            )
          )
      ) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    elsif not exists (select 1 from private.my_scope() where is_global) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context('Registered vessel in fleet database');

  insert into fleet.ship (
    imo_number,
    name,
    previous_names,
    flag_code,
    type_iacs,
    type_mms,
    type_other,
    status,
    administration_type,
    classed_by,
    previous_society,
    dual_class,
    class_status,
    class_entry_date,
    gross_tonnage,
    net_tons,
    national_tons,
    deadweight,
    light_ship,
    ballast_capacity,
    equipment_number,
    length,
    length_oa,
    length_bp,
    moulded_breadth,
    moulded_depth,
    moulded_draft,
    design_draft,
    build_year,
    build_date,
    contract_date,
    keel_laid_date,
    commissioning_date,
    port_of_registry,
    date_of_registry,
    registry_number,
    official_number,
    call_sign,
    signal_letter,
    mmsi_number,
    builder_org_id,
    yard_hull_no,
    imo_exemption_code,
    imo_exemption_note,
    responsible_office_unit_id,
    created_by,
    updated_by
  ) values (
    v_imo,
    v_name,
    v_previous_names,
    v_flag,
    v_type_iacs,
    v_type_mms,
    v_type_other,
    v_status,
    v_admin_type,
    v_classed_by,
    v_previous_society,
    v_dual_class,
    v_class_status,
    p_class_entry_date,
    p_gross_tonnage,
    p_net_tons,
    p_national_tons,
    p_deadweight,
    p_light_ship,
    p_ballast_capacity,
    p_equipment_number,
    p_length,
    p_length_oa,
    p_length_bp,
    p_moulded_breadth,
    p_moulded_depth,
    p_moulded_draft,
    p_design_draft,
    p_build_year,
    p_build_date,
    p_contract_date,
    p_keel_laid_date,
    p_commissioning_date,
    v_port,
    p_date_of_registry,
    v_registry_number,
    v_official_number,
    v_call_sign,
    v_signal_letter,
    v_mmsi,
    p_builder_org_id,
    v_yard_hull_no,
    v_imo_exemption_code,
    v_imo_exemption_note,
    v_responsible_office_unit_id,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  if p_builder_org_id is not null and not exists (
    select 1 from fleet.ship_party
     where ship_id = v_id and org_id = p_builder_org_id and party_role = 'builder'
  ) then
    insert into fleet.ship_party (ship_id, org_id, party_role, created_by, updated_by)
    values (v_id, p_builder_org_id, 'builder', private.uid(), private.uid());
  end if;

  for v_party in select value from jsonb_array_elements(v_parties) loop
    if jsonb_typeof(v_party) <> 'object' then
      raise exception 'invalid_parties_payload' using errcode = '22023';
    end if;

    v_party_org_text := nullif(btrim(coalesce(v_party ->> 'org_id', '')), '');
    if v_party_org_text is null
       or v_party_org_text !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
    v_party_org_id := v_party_org_text::uuid;

    if not exists (select 1 from party.organization where id = v_party_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;

    v_party_role := coalesce(nullif(lower(btrim(v_party ->> 'party_role')), ''), 'registered_owner');
    if v_party_role not in (
      'registered_owner',
      'bareboat_charterer',
      'doc_company',
      'ism_manager',
      'isps_operator',
      'commercial_operator',
      'builder',
      'agent',
      'mlc_owner'
    ) then
      raise exception 'invalid_party_role' using errcode = '22023';
    end if;

    if exists (
      select 1 from fleet.ship_party
       where ship_id = v_id
         and org_id = v_party_org_id
         and party_role = v_party_role
    ) then
      raise exception 'duplicate_ship_party' using errcode = '23505';
    end if;

    insert into fleet.ship_party (
      ship_id,
      org_id,
      party_role,
      created_by,
      updated_by
    ) values (
      v_id,
      v_party_org_id,
      v_party_role,
      private.uid(),
      private.uid()
    );
  end loop;

  perform private.emit_event(
    case when v_status = 'under_construction' then 'fleet.ship.newbuilding_registered' else 'fleet.ship.registered' end,
    'success',
    'ship',
    v_id,
    v_responsible_office_unit_id,
    null,
    jsonb_build_object(
      'imo_number', v_imo,
      'name', v_name,
      'flag_code', v_flag,
      'type_iacs', v_type_iacs,
      'responsible_office_unit_id', v_responsible_office_unit_id,
      'party_count', jsonb_array_length(v_parties)
    )
  );

  return v_id;
end;
$$;

create function api.ship_set_responsible_office(
  p_ship_id uuid,
  p_responsible_office_unit_id uuid,
  p_reason text default 'Updated vessel responsible office',
  p_expected_row_version integer default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated vessel responsible office');
  v_ship fleet.ship;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.ship.responsible_office.set');

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if p_expected_row_version is not null and v_ship.row_version <> p_expected_row_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if p_responsible_office_unit_id is not null and not exists (
    select 1 from core.org_unit u
     where u.id = p_responsible_office_unit_id
       and u.unit_type in ('station', 'regional_office')
       and u.active is true
  ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;

  if v_role <> 'int_sysadmin' and p_responsible_office_unit_id is not null then
    perform private.assert_in_scope(p_responsible_office_unit_id);
  end if;

  perform private.set_change_context(v_reason);

  update fleet.ship
     set responsible_office_unit_id = p_responsible_office_unit_id,
         updated_by = private.uid()
   where id = p_ship_id;

  perform private.emit_event(
    'fleet.ship.responsible_office_changed',
    'success',
    'ship',
    p_ship_id,
    coalesce(p_responsible_office_unit_id, v_ship.responsible_office_unit_id),
    v_reason,
    jsonb_build_object(
      'imo_number', v_ship.imo_number,
      'previous_office_unit_id', v_ship.responsible_office_unit_id,
      'new_office_unit_id', p_responsible_office_unit_id
    )
  );
end;
$$;

create function api.ship_set_classification_society(
  p_ship_id uuid,
  p_field text,
  p_society_code text,
  p_reason text default 'Updated vessel classification society'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_field text := lower(btrim(coalesce(p_field, '')));
  v_society_code text := nullif(upper(btrim(p_society_code)), '');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated vessel classification society');
  v_ship fleet.ship;
  v_previous_society_code text;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.ship.classification_society.set');

  if v_field not in ('classed_by', 'previous_society', 'dual_class') then
    raise exception 'invalid_classification_society_field' using errcode = '22023';
  end if;

  if v_society_code is not null
     and not exists (select 1 from core.classification_society where code = v_society_code) then
    raise exception 'classification_society_not_found' using errcode = 'P0002';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- ADR-0046 (WP2): Prevent bypassing Class Admission / TOCA to self-assign RINA class.
  if v_field = 'classed_by' and v_society_code = private.own_society_code() then
    raise exception 'rina_class_requires_admission: direct RINA class assignment requires an approved Class Admission decision'
      using errcode = '42501';
  end if;

  v_previous_society_code := case v_field
    when 'classed_by' then v_ship.classed_by
    when 'previous_society' then v_ship.previous_society
    when 'dual_class' then v_ship.dual_class
  end;

  perform private.set_change_context(v_reason);

  update fleet.ship
     set classed_by = case when v_field = 'classed_by' then v_society_code else classed_by end,
         previous_society = case when v_field = 'previous_society' then v_society_code else previous_society end,
         dual_class = case when v_field = 'dual_class' then v_society_code else dual_class end,
         updated_by = private.uid()
   where id = p_ship_id;

  perform private.emit_event(
    'fleet.ship.classification_society_changed',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'imo_number', v_ship.imo_number,
      'field', v_field,
      'previous_society_code', v_previous_society_code,
      'new_society_code', v_society_code
    )
  );
end;
$$;

revoke all on function api.ship_create(
  text, text, text, text, text, text, text, text, text, text,
  text, text, date, text, numeric, numeric, numeric, integer, numeric, numeric,
  integer, numeric, numeric, numeric, numeric, numeric, numeric, numeric, integer, date,
  date, date, date, text, date, text, text, text, text, text,
  jsonb, uuid, uuid, text, text, text
) from public;
grant execute on function api.ship_create(
  text, text, text, text, text, text, text, text, text, text,
  text, text, date, text, numeric, numeric, numeric, integer, numeric, numeric,
  integer, numeric, numeric, numeric, numeric, numeric, numeric, numeric, integer, date,
  date, date, date, text, date, text, text, text, text, text,
  jsonb, uuid, uuid, text, text, text
) to
  int_surveyor, int_auditor, int_coordinator, int_manager;
revoke all on function api.ship_set_responsible_office(uuid, uuid, text, integer) from public;
grant execute on function api.ship_set_responsible_office(uuid, uuid, text, integer) to
  int_surveyor, int_auditor, int_coordinator, int_manager;
revoke all on function api.ship_set_classification_society(uuid, text, text, text) from public;
grant execute on function api.ship_set_classification_society(uuid, text, text, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

-- ADR-0046 (WP2): Controlled, audited update of vessel particulars, delivery date, and flag.
create function api.ship_update_particulars(
  p_ship_id uuid,
  p_expected_row_version integer,
  p_reason text,
  p_flag_code text default null,
  p_delivery_date date default null,
  p_gross_tonnage numeric default null,
  p_deadweight integer default null,
  p_length numeric default null,
  p_type_iacs text default null,
  p_type_mms text default null,
  p_is_international_voyage boolean default null,
  p_is_commercial boolean default null,
  p_is_inland_waterway boolean default null,
  p_max_passengers integer default null,
  p_certified_persons_count integer default null,
  p_has_ballast_water_tanks boolean default null,
  p_propulsion_power_kw integer default null,
  p_port_of_registry text default null,
  p_call_sign text default null,
  p_mmsi_number text default null,
  p_is_self_propelled boolean default null,
  p_status text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text;
  v_ship fleet.ship;
  v_reason text := nullif(btrim(p_reason), '');
  v_flag text := nullif(upper(btrim(p_flag_code)), '');
  v_type_iacs text := nullif(upper(btrim(p_type_iacs)), '');
  v_type_mms text := nullif(upper(btrim(p_type_mms)), '');
  v_status text := nullif(lower(btrim(p_status)), '');
  v_eff_status text;
  v_eff_flag text;
  v_new_version integer;
begin
  v_role := private.assert_role_in(array['int_coordinator', 'int_manager', 'int_surveyor']);
  perform private.assert_authority('fleet.ship.create');

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_ship.row_version <> p_expected_row_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  if v_flag is not null and not exists (select 1 from core.flag where code = v_flag) then
    raise exception 'flag_not_found' using errcode = 'P0002';
  end if;
  if v_type_iacs is not null and not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = 'P0002';
  end if;
  if v_type_mms is not null and not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = 'P0002';
  end if;
  if v_status is not null and not exists (select 1 from core.ship_status where code = v_status) then
    raise exception 'ship_status_not_found' using errcode = 'P0002';
  end if;

  v_eff_status := coalesce(v_status, v_ship.status);
  v_eff_flag := coalesce(v_flag, v_ship.flag_code);
  if v_eff_status <> 'under_construction' and v_eff_flag is null then
    raise exception 'flag_required_for_status' using errcode = '22023';
  end if;
  if v_eff_status <> 'under_construction' and v_ship.imo_number is null and v_ship.imo_exemption_code is null then
    raise exception 'imo_or_exemption_required' using errcode = '22023';
  end if;

  perform private.set_change_context(v_reason);

  update fleet.ship
     set flag_code = coalesce(v_flag, flag_code),
         status = coalesce(v_status, status),
         delivery_date = coalesce(p_delivery_date, delivery_date),
         gross_tonnage = coalesce(p_gross_tonnage, gross_tonnage),
         deadweight = coalesce(p_deadweight, deadweight),
         length = coalesce(p_length, length),
         type_iacs = coalesce(v_type_iacs, type_iacs),
         type_mms = coalesce(v_type_mms, type_mms),
         is_international_voyage = coalesce(p_is_international_voyage, is_international_voyage),
         is_commercial = coalesce(p_is_commercial, is_commercial),
         is_inland_waterway = coalesce(p_is_inland_waterway, is_inland_waterway),
         max_passengers = coalesce(p_max_passengers, max_passengers),
         certified_persons_count = coalesce(p_certified_persons_count, certified_persons_count),
         has_ballast_water_tanks = coalesce(p_has_ballast_water_tanks, has_ballast_water_tanks),
         is_self_propelled = coalesce(p_is_self_propelled, is_self_propelled),
         propulsion_power_kw = coalesce(p_propulsion_power_kw, propulsion_power_kw),
         port_of_registry = coalesce(left(nullif(btrim(p_port_of_registry), ''), 50), port_of_registry),
         call_sign = coalesce(left(nullif(btrim(p_call_sign), ''), 10), call_sign),
         mmsi_number = coalesce(left(nullif(btrim(p_mmsi_number), ''), 10), mmsi_number),
         updated_by = private.uid()
   where id = p_ship_id
   returning row_version into v_new_version;

  -- Keep additional ship types disjoint from updated primary type pair.
  if v_type_iacs is not null or v_type_mms is not null then
    delete from fleet.ship_additional_type
     where ship_id = p_ship_id
       and type_iacs = coalesce(v_type_iacs, v_ship.type_iacs)
       and type_mms = coalesce(v_type_mms, v_ship.type_mms);
  end if;

  perform private.emit_event(
    'fleet.ship.particulars_updated',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'imo_number', v_ship.imo_number,
      'previous_flag_code', v_ship.flag_code,
      'new_flag_code', coalesce(v_flag, v_ship.flag_code),
      'delivery_date', coalesce(p_delivery_date, v_ship.delivery_date)
    )
  );

  return v_new_version;
end;
$$;

revoke all on function api.ship_update_particulars(
  uuid, integer, text, text, date, numeric, integer, numeric, text, text,
  boolean, boolean, boolean, integer, integer, boolean, integer, text, text, text, boolean, text
) from public;
grant execute on function api.ship_update_particulars(
  uuid, integer, text, text, date, numeric, integer, numeric, text, text,
  boolean, boolean, boolean, integer, integer, boolean, integer, text, text, text, boolean, text
) to int_surveyor, int_coordinator, int_manager;

create function api.ship_additional_type_add(
  p_ship_id uuid,
  p_type_iacs text,
  p_type_mms text,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text;
  v_ship fleet.ship;
  v_type_iacs text := nullif(upper(btrim(p_type_iacs)), '');
  v_type_mms text := nullif(upper(btrim(p_type_mms)), '');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Added additional vessel type');
  v_id uuid;
begin
  v_role := private.assert_role_in(array['int_coordinator', 'int_manager', 'int_surveyor']);
  perform private.assert_authority('fleet.ship.create');

  if v_type_iacs is null or not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = 'P0002';
  end if;
  if v_type_mms is null or not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = 'P0002';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_type_iacs = v_ship.type_iacs and v_type_mms = v_ship.type_mms then
    raise exception 'additional_type_matches_primary' using errcode = '22023';
  end if;

  if exists (
    select 1
      from fleet.ship_additional_type
     where ship_id = p_ship_id
       and type_iacs = v_type_iacs
       and type_mms = v_type_mms
  ) then
    raise exception 'additional_type_already_exists' using errcode = '23505';
  end if;

  perform private.set_change_context(v_reason);

  insert into fleet.ship_additional_type (ship_id, type_iacs, type_mms, created_by, updated_by)
  values (p_ship_id, v_type_iacs, v_type_mms, private.uid(), private.uid())
  returning id into v_id;

  perform private.emit_event(
    'fleet.ship.additional_type_updated',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'action', 'add',
      'additional_type_id', v_id,
      'type_iacs', v_type_iacs,
      'type_mms', v_type_mms
    )
  );

  return v_id;
end;
$$;

revoke all on function api.ship_additional_type_add(uuid, text, text, text) from public;
grant execute on function api.ship_additional_type_add(uuid, text, text, text) to
  int_surveyor, int_coordinator, int_manager;

create function api.ship_additional_type_remove(
  p_additional_type_id uuid,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text;
  v_row fleet.ship_additional_type;
  v_ship fleet.ship;
  v_reason text := nullif(btrim(p_reason), '');
begin
  v_role := private.assert_role_in(array['int_coordinator', 'int_manager', 'int_surveyor']);
  perform private.assert_authority('fleet.ship.create');

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row from fleet.ship_additional_type where id = p_additional_type_id for update;
  if not found then
    raise exception 'additional_type_not_found' using errcode = 'P0002';
  end if;

  select * into v_ship from fleet.ship where id = v_row.ship_id for update;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  perform private.set_change_context(v_reason);

  delete from fleet.ship_additional_type where id = p_additional_type_id;

  perform private.emit_event(
    'fleet.ship.additional_type_updated',
    'success',
    'ship',
    v_row.ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'action', 'remove',
      'additional_type_id', p_additional_type_id,
      'type_iacs', v_row.type_iacs,
      'type_mms', v_row.type_mms
    )
  );

  return true;
end;
$$;

revoke all on function api.ship_additional_type_remove(uuid, text) from public;
grant execute on function api.ship_additional_type_remove(uuid, text) to
  int_surveyor, int_coordinator, int_manager;

create function api.ship_assign_imo(
  p_ship_id uuid,
  p_imo_number text,
  p_expected_row_version integer,
  p_reason text
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_imo text := nullif(btrim(coalesce(p_imo_number, '')), '');
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_new_version integer;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager']);
  perform private.assert_not_break_glass('fleet.ship.newbuilding.register');
  perform private.assert_authority('fleet.ship.newbuilding.register');

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_imo is null or not private.is_valid_imo_number(v_imo) then
    raise exception 'invalid_imo_number' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_ship.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_ship.imo_number is not null then
    raise exception 'imo_already_assigned' using errcode = '22023';
  end if;
  if exists (select 1 from fleet.ship where imo_number = v_imo) then
    raise exception 'imo_number_already_exists' using errcode = '23505';
  end if;

  perform private.set_change_context(v_reason);
  perform set_config('mms.allow_imo_assign', 'on', true);

  update fleet.ship
     set imo_number = v_imo,
         imo_exemption_code = null,
         imo_exemption_note = null,
         updated_by = private.uid()
   where id = p_ship_id
   returning row_version into v_new_version;

  perform private.emit_event(
    'fleet.ship.imo_assigned',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'imo_number', v_imo,
      'cleared_exemption_code', v_ship.imo_exemption_code
    )
  );

  return v_new_version;
end;
$$;
revoke all on function api.ship_assign_imo(uuid, text, integer, text) from public;
grant execute on function api.ship_assign_imo(uuid, text, integer, text) to int_coordinator, int_manager;

create function api.ship_set_imo_exemption(
  p_ship_id uuid,
  p_code text,
  p_note text,
  p_expected_row_version integer,
  p_reason text
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_code text := nullif(lower(btrim(coalesce(p_code, ''))), '');
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_new_version integer;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager']);
  perform private.assert_not_break_glass('fleet.ship.newbuilding.register');
  perform private.assert_authority('fleet.ship.newbuilding.register');

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_code is null or v_code not in (
    'below_scheme_tonnage', 'no_mechanical_propulsion', 'pleasure_yacht_not_trading', 'other'
  ) then
    raise exception 'invalid_imo_exemption_code' using errcode = '22023';
  end if;
  if v_code = 'other' and length(coalesce(v_note, '')) < 3 then
    raise exception 'imo_exemption_note_required' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_ship.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_ship.imo_number is not null then
    raise exception 'imo_already_assigned' using errcode = '22023';
  end if;

  perform private.set_change_context(v_reason);

  update fleet.ship
     set imo_exemption_code = v_code,
         imo_exemption_note = v_note,
         updated_by = private.uid()
   where id = p_ship_id
   returning row_version into v_new_version;

  perform private.emit_event(
    'fleet.ship.imo_exemption_set',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'imo_exemption_code', v_code,
      'imo_exemption_note', v_note
    )
  );

  return v_new_version;
end;
$$;
revoke all on function api.ship_set_imo_exemption(uuid, text, text, integer, text) from public;
grant execute on function api.ship_set_imo_exemption(uuid, text, text, integer, text) to int_coordinator, int_manager;
