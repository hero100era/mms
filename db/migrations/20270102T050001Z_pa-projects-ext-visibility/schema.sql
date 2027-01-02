set local search_path = '';

alter policy org_unit_ext_read on core.org_unit
  using (unit_type in ('station', 'regional_office', 'plan_approval_centre') and active);

create or replace view api.pa_projects with (security_invoker = true) as
select
  p.id,
  p.project_no,
  p.project_kind,
  p.title,
  p.office_unit_id,
  ou.code as office_unit_code,
  ou.name as office_unit_name,
  p.handling_unit_id,
  hu.code as handling_unit_code,
  hu.name as handling_unit_name,
  p.class_admission_requirement_id,
  p.status,
  p.closed_reason,
  (select count(*)::int from pa.project_vessel pv where pv.project_id = p.id and pv.is_active is true) as active_vessel_count,
  (select count(*)::int from pa.construction_contract cc where cc.project_id = p.id) as contract_count,
  (select o.name
     from pa.project_party pp
     join party.organization o on o.id = pp.org_id
    where pp.project_id = p.id and pp.party_role = 'applicant'
    order by pp.created_at asc limit 1) as primary_applicant_name,
  p.created_at,
  p.created_by,
  p.updated_at,
  p.updated_by,
  p.row_version
from pa.project p
left join core.org_unit ou on ou.id = p.office_unit_id
left join core.org_unit hu on hu.id = p.handling_unit_id;
