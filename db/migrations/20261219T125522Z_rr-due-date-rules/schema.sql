-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION compute_retroactive_due_date(
    p_ship_id uuid,
    p_req_id uuid
)
RETURNS TABLE(computed_due_date date, due_survey_audit_id uuid)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req core.retroactive_requirement;
  v_sa_id uuid;
  v_sa_due date;
  v_due date;
  v_has_certs boolean;
begin
  select * into v_req from core.retroactive_requirement where id = p_req_id;
  if not found then
    return query select null::date, null::uuid;
    return;
  end if;

  if v_req.due_rule_type = 'fixed_date' then
    v_due := v_req.fixed_due_date;
  elsif v_req.due_rule_type = 'immediate' then
    v_due := v_req.effective_date;
  elsif v_req.due_rule_type = 'first_survey_on_or_after' then
    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and sa.survey_catalog_id = v_req.due_survey_catalog_id
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) >= v_req.effective_date
     order by coalesce(sa.extension_until, sa.postponement_date, sa.due_date) asc, sa.id asc
     limit 1;
    v_due := coalesce(v_sa_due, v_req.not_later_than_date, v_req.effective_date);
  elsif v_req.due_rule_type = 'first_survey_any_on_or_after' then
    -- IMO MSC.1/Circ.1290 "First Survey": first Annual, Intermediate, Periodical, or Renewal survey
    -- of the affected certificate(s) on or after effective_date (whichever comes first).
    select exists (
      select 1 from core.retroactive_requirement_certificate rrc
       where rrc.retroactive_requirement_id = p_req_id
    ) into v_has_certs;

    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
      join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and (
         sac.obligation_kind in ('annual', 'intermediate', 'periodical', 'renewal')
         or sac.survey_audit_type_code in ('A', 'In', 'P', 'R')
       )
       and (
         not v_has_certs
         or exists (
           select 1 from core.retroactive_requirement_certificate rrc
            where rrc.retroactive_requirement_id = p_req_id
              and rrc.certificate_type_code = sac.certificate_type_code
         )
       )
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) >= v_req.effective_date
     order by coalesce(sa.extension_until, sa.postponement_date, sa.due_date) asc, sa.id asc
     limit 1;
    v_due := coalesce(v_sa_due, v_req.not_later_than_date, v_req.effective_date);
  elsif v_req.due_rule_type = 'first_intermediate_or_renewal_on_or_after' then
    -- IACS / MARPOL standard: first Intermediate or Renewal survey of the affected certificate(s)
    -- on or after effective_date (whichever comes first).
    select exists (
      select 1 from core.retroactive_requirement_certificate rrc
       where rrc.retroactive_requirement_id = p_req_id
    ) into v_has_certs;

    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
      join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and (
         sac.obligation_kind in ('intermediate', 'renewal')
         or sac.survey_audit_type_code in ('In', 'R')
       )
       and (
         not v_has_certs
         or exists (
           select 1 from core.retroactive_requirement_certificate rrc
            where rrc.retroactive_requirement_id = p_req_id
              and rrc.certificate_type_code = sac.certificate_type_code
         )
       )
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) >= v_req.effective_date
     order by coalesce(sa.extension_until, sa.postponement_date, sa.due_date) asc, sa.id asc
     limit 1;
    v_due := coalesce(v_sa_due, v_req.not_later_than_date, v_req.effective_date);
  elsif v_req.due_rule_type = 'next_drydock_on_or_after' then
    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
      left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and (
         sac.code in ('CL-DD', 'CL-BS', 'DD', 'BS', 'CL-IS')
         or upper(sa.description) like '%DRY%DOCK%'
         or upper(sa.description) like '%BOTTOM%'
       )
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) >= v_req.effective_date
     order by coalesce(sa.extension_until, sa.postponement_date, sa.due_date) asc, sa.id asc
     limit 1;
    v_due := coalesce(v_sa_due, v_req.not_later_than_date, v_req.effective_date);
  else
    v_due := v_req.effective_date;
  end if;

  if v_req.not_later_than_date is not null and v_due is not null and v_due > v_req.not_later_than_date then
    v_due := v_req.not_later_than_date;
  end if;

  return query select v_due, v_sa_id;
end;
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE retroactive_requirement DROP CONSTRAINT retroactive_requirement_due_rule_ck;

ALTER TABLE core.retroactive_requirement
ADD CONSTRAINT retroactive_requirement_due_rule_ck CHECK (due_rule_type IN ('fixed_date'::text, 'first_survey_on_or_after'::text, 'first_survey_any_on_or_after'::text, 'first_intermediate_or_renewal_on_or_after'::text, 'next_drydock_on_or_after'::text, 'immediate'::text)) NOT VALID;

ALTER TABLE core.retroactive_requirement VALIDATE CONSTRAINT retroactive_requirement_due_rule_ck;

ALTER TABLE retroactive_requirement DROP CONSTRAINT retroactive_requirement_due_rule_fields_ck;

ALTER TABLE core.retroactive_requirement
ADD CONSTRAINT retroactive_requirement_due_rule_fields_ck CHECK (due_rule_type = 'fixed_date'::text AND fixed_due_date IS NOT NULL OR due_rule_type = 'first_survey_on_or_after'::text AND due_survey_catalog_id IS NOT NULL OR (due_rule_type IN ('first_survey_any_on_or_after'::text, 'first_intermediate_or_renewal_on_or_after'::text, 'next_drydock_on_or_after'::text, 'immediate'::text))) NOT VALID;

ALTER TABLE core.retroactive_requirement VALIDATE CONSTRAINT retroactive_requirement_due_rule_fields_ck;
