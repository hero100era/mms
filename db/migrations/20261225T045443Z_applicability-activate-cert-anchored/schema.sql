-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE ship ALTER COLUMN is_international_voyage SET DEFAULT true;

ALTER TABLE ship ALTER COLUMN is_commercial SET DEFAULT true;

ALTER TABLE ship ALTER COLUMN is_inland_waterway SET DEFAULT false;

ALTER TABLE ship ALTER COLUMN max_passengers SET DEFAULT 0;

ALTER TABLE ship ALTER COLUMN certified_persons_count SET DEFAULT 25;

ALTER TABLE ship ALTER COLUMN has_ballast_water_tanks SET DEFAULT true;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION ship_applicability_activate(
    p_assessment_id uuid,
    p_idempotency_key text,
    p_reason text DEFAULT 'Activated approved vessel regulatory profile and synced obligations'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_a fleet.ship_applicability_assessment;
  v_ship fleet.ship;
  v_dec record;
  v_cert fleet.certificate;
  v_cat record;
  v_existing_sa record;
  v_cycle_id uuid;
  v_obl_kind text;
  v_win record;
  v_sched_status text;
  v_sa_id uuid;
  v_has_periodic boolean;
  v_active_cert_codes text[] := '{}'::text[];
  v_created integer := 0;
  v_reused integer := 0;
  v_awaiting_cert integer := 0;
  v_deactivated integer := 0;
  v_skipped integer := 0;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager']);
  select * into v_a from fleet.ship_applicability_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'assessment_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id for update;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- Idempotency check
  if v_a.status = 'activated' and v_a.activation_ref = p_idempotency_key then
    return jsonb_build_object(
      'assessmentId', p_assessment_id,
      'idempotentReplay', true,
      'created', 0,
      'reused', 0,
      'awaitingCertificate', 0,
      'deactivated', 0,
      'skipped', 0
    );
  end if;

  if v_a.status <> 'approved' then
    raise exception 'assessment_must_be_approved' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason);

  for v_dec in
    select *
      from fleet.ship_applicability_decision
     where assessment_id = p_assessment_id
       and target_kind = 'certificate'
       and decision = 'REQUIRED'
     order by target_code
  loop
    -- Only track periodic obligations for delegated statutory certs or Class (CL)
    if v_dec.target_code <> 'CL' and coalesce(v_dec.delegation_route, 'not_delegated') = 'not_delegated' then
      v_skipped := v_skipped + 1;
      continue;
    end if;

    v_active_cert_codes := array_append(v_active_cert_codes, v_dec.target_code);

    -- Check whether this certificate type carries any periodic survey/audit obligations
    -- (Permanent/one-off certificates such as TM, AFS, EE do not own a 5-year survey cycle.)
    select exists (
      select 1
        from core.survey_audit_catalog c
       where c.certificate_type_code = v_dec.target_code
         and c.is_periodical is true
         and c.is_active is true
    ) into v_has_periodic;

    if not v_has_periodic then
      continue;
    end if;

    -- Locate the vessel's authoritative active certificate with a real expiry date.
    -- Per IMO HSSC (Res. A.1207(34)) & IACS UR Z7, survey cycles must anchor to real
    -- certificate expiry/anniversary dates—never to the applicability assessment date.
    select * into v_cert
      from fleet.certificate fc
     where fc.ship_id = v_ship.id
       and fc.cert_code = v_dec.target_code
       and fc.is_active is true
       and fc.expiry_date is not null
     order by case fc.validity_type when 'F' then 0 when 'I' then 1 else 2 end,
              fc.expiry_date desc,
              fc.created_at desc
     limit 1;

    if not found then
      -- No active certificate issued yet (newbuild / pre-TOCA / newly applicable):
      -- reuse any already-scheduled active obligation, otherwise await certificate issuance.
      for v_cat in
        select id
          from core.survey_audit_catalog
         where certificate_type_code = v_dec.target_code
           and is_periodical is true
           and is_active is true
         order by id
      loop
        select id, survey_cycle_id into v_existing_sa
          from fleet.survey_audit
         where ship_id = v_ship.id
           and survey_catalog_id = v_cat.id
           and is_active is true
         limit 1;

        if found then
          v_reused := v_reused + 1;
          update fleet.ship_applicability_decision
             set materialized_survey_cycle_id = coalesce(materialized_survey_cycle_id, v_existing_sa.survey_cycle_id),
                 materialized_survey_audit_id = coalesce(materialized_survey_audit_id, v_existing_sa.id),
                 updated_by = private.uid()
           where id = v_dec.id;
        end if;
      end loop;

      v_awaiting_cert := v_awaiting_cert + 1;
      continue;
    end if;

    -- Materialize scheduled periodic obligations anchored to the certificate's canonical cycle & windows
    for v_cat in
      select id, code, name, obligation_kind, survey_audit_type_code, item_kind
        from core.survey_audit_catalog
       where certificate_type_code = v_dec.target_code
         and is_periodical is true
         and is_active is true
       order by id
    loop
      select id, survey_cycle_id into v_existing_sa
        from fleet.survey_audit
       where ship_id = v_ship.id
         and survey_catalog_id = v_cat.id
         and is_active is true
       limit 1;

      if found then
        v_reused := v_reused + 1;
        v_cycle_id := v_existing_sa.survey_cycle_id;
        v_sa_id := v_existing_sa.id;
      else
        v_cycle_id := private.ensure_ship_survey_cycle(
          v_ship.id,
          v_cert.id,
          v_cat.id,
          v_cert.expiry_date,
          null
        );

        v_obl_kind := coalesce(
          v_cat.obligation_kind,
          private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind)
        );

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_cycle_id, v_obl_kind, null, null, v_cat.id) w;

        v_sched_status := case
          when v_win.window_to is not null and current_date > v_win.window_to then 'O'
          when v_win.window_from is not null and current_date >= v_win.window_from then 'D'
          else 'B'
        end;

        insert into fleet.survey_audit (
          ship_id, certificate_type_code, certificate_id, survey_cycle_id, survey_catalog_id,
          obligation_kind, description, place_held,
          due_date, window_from, window_to, schedule_status, is_active, created_by
        ) values (
          v_ship.id, v_dec.target_code, v_cert.id, v_cycle_id, v_cat.id,
          v_obl_kind, left(v_cat.name, 120), coalesce(v_ship.port_of_registry, 'TBD'),
          v_win.due_date, v_win.window_from, v_win.window_to, v_sched_status, true, private.uid()
        ) returning id into v_sa_id;
        v_created := v_created + 1;
      end if;

      update fleet.ship_applicability_decision
         set materialized_survey_cycle_id = coalesce(materialized_survey_cycle_id, v_cycle_id),
             materialized_survey_audit_id = coalesce(materialized_survey_audit_id, v_sa_id),
             updated_by = private.uid()
       where id = v_dec.id;
    end loop;
  end loop;

  -- Delta reconciliation: deactivate un-ordered, un-commenced obligations for certificates
  -- evaluated in this assessment that are now NOT_APPLICABLE or not_delegated.
  update fleet.survey_audit sa
     set is_active = false,
         updated_by = private.uid()
   where sa.ship_id = v_ship.id
     and sa.is_active is true
     and sa.certificate_type_code is not null
     and not (sa.certificate_type_code = any(v_active_cert_codes))
     and sa.is_ordered is false
     and sa.commenced_date is null
     and sa.completed_for_cycle is false
     and exists (
       select 1
         from fleet.ship_applicability_decision d
        where d.assessment_id = p_assessment_id
          and d.target_kind = 'certificate'
          and d.target_code = sa.certificate_type_code
     );
  get diagnostics v_deactivated = row_count;

  update fleet.ship_applicability_assessment
     set status = 'activated',
         activated_by = private.uid(),
         activated_at = now(),
         activation_ref = p_idempotency_key,
         updated_by = private.uid()
   where id = p_assessment_id;

  perform private.emit_event(
    'fleet.ship.applicability_activated', 'success', 'ship', v_ship.id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object(
      'assessment_id', p_assessment_id,
      'created', v_created,
      'reused', v_reused,
      'awaiting_certificate', v_awaiting_cert,
      'deactivated', v_deactivated,
      'skipped', v_skipped
    )
  );

  return jsonb_build_object(
    'assessmentId', p_assessment_id,
    'idempotentReplay', false,
    'created', v_created,
    'reused', v_reused,
    'awaitingCertificate', v_awaiting_cert,
    'deactivated', v_deactivated,
    'skipped', v_skipped
  );
end;
$$;
