-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE ship_applicability_assessment DROP COLUMN submitted_by;

ALTER TABLE ship_applicability_assessment DROP COLUMN submitted_at;

ALTER TABLE ship_applicability_assessment DROP COLUMN approved_by;

ALTER TABLE ship_applicability_assessment DROP COLUMN approved_at;

ALTER TABLE ship_applicability_assessment DROP CONSTRAINT ship_app_assess_status_ck;

ALTER TABLE fleet.ship_applicability_assessment
ADD CONSTRAINT ship_app_assess_status_ck CHECK (status IN ('draft'::text, 'evaluated'::text, 'needs_information'::text, 'activated'::text, 'superseded'::text, 'rejected'::text)) NOT VALID;

ALTER TABLE fleet.ship_applicability_assessment VALIDATE CONSTRAINT ship_app_assess_status_ck;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION ship_applicability_approve(p_assessment_id uuid, p_expected_version integer, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION ship_applicability_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_applicability_approve(p_assessment_id uuid, p_expected_version integer, p_reason text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION ship_applicability_approve(p_assessment_id uuid, p_expected_version integer, p_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_applicability_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_applicability_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_applicability_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) FROM int_surveyor;

DROP FUNCTION IF EXISTS ship_applicability_submit(uuid, integer, text);

DROP FUNCTION IF EXISTS ship_applicability_approve(uuid, integer, text);

DROP VIEW IF EXISTS ship_applicability_assessments RESTRICT;

CREATE OR REPLACE VIEW ship_applicability_assessments WITH (security_invoker=true) AS
 SELECT id,
    ship_id,
    context,
    revision_no,
    status,
    effective_date,
    input_snapshot,
    input_digest,
    activated_by,
    activated_at,
    activation_ref,
    created_at,
    updated_at,
    row_version
   FROM fleet.ship_applicability_assessment a;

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
  perform private.assert_role_in(array['int_coordinator', 'int_manager', 'int_compliance']);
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

  if exists (
    select 1 from fleet.ship_applicability_decision
     where assessment_id = p_assessment_id
       and decision = 'UNDETERMINED'
  ) then
    raise exception 'undetermined_applicability_rows_remain: resolve missing ship particulars before activating'
      using errcode = '22023';
  end if;

  if v_a.status not in ('draft', 'evaluated') then
    raise exception 'invalid_assessment_transition' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason);

  -- Supersede any prior activated assessment for the same (ship, context)
  update fleet.ship_applicability_assessment
     set status = 'superseded', updated_by = private.uid()
   where ship_id = v_a.ship_id
     and context = v_a.context
     and id <> p_assessment_id
     and status = 'activated';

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

    -- Delegate periodic cycle & obligation materialization to shared WS3 helper
    declare
      v_sync jsonb;
    begin
      v_sync := private.sync_certificate_survey_obligations(v_ship.id, v_cert.id, null, '{}'::text[]);
      v_created := v_created + coalesce((v_sync->>'created')::integer, 0);
      v_reused := v_reused + coalesce((v_sync->>'reused')::integer, 0);

      select sa.id, sa.survey_cycle_id into v_existing_sa
        from fleet.survey_audit sa
       where sa.ship_id = v_ship.id
         and sa.certificate_id = v_cert.id
         and sa.is_active is true
       order by sa.id
       limit 1;

      if found then
        update fleet.ship_applicability_decision
           set materialized_survey_cycle_id = coalesce(materialized_survey_cycle_id, v_existing_sa.survey_cycle_id),
               materialized_survey_audit_id = coalesce(materialized_survey_audit_id, v_existing_sa.id),
               updated_by = private.uid()
         where id = v_dec.id;
      end if;
    end;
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

CREATE OR REPLACE FUNCTION ship_applicability_create(
    p_ship_id uuid,
    p_context text DEFAULT 'registration',
    p_effective_date date DEFAULT CURRENT_DATE,
    p_reason text DEFAULT 'Created regulatory applicability assessment'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_preview jsonb;
  v_rev integer;
  v_id uuid;
  v_item jsonb;
  v_has_unknown boolean := false;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.ship.create');

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  v_preview := api.ship_applicability_preview(p_ship_id, p_effective_date);

  select coalesce(max(revision_no), 0) + 1
    into v_rev
    from fleet.ship_applicability_assessment
   where ship_id = p_ship_id
     and context = p_context;

  select exists (
    select 1 from jsonb_array_elements(v_preview->'decisions') d
     where d->>'decision' = 'UNDETERMINED'
  ) into v_has_unknown;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Created applicability assessment'));

  insert into fleet.ship_applicability_assessment (
    ship_id, context, revision_no, status, effective_date,
    input_snapshot, input_digest, created_by
  ) values (
    p_ship_id, p_context, v_rev,
    case when v_has_unknown then 'needs_information' else 'evaluated' end,
    p_effective_date,
    v_preview->'inputSnapshot',
    v_preview->>'inputHash',
    private.uid()
  ) returning id into v_id;

  for v_item in select * from jsonb_array_elements(v_preview->'decisions') loop
    insert into fleet.ship_applicability_decision (
      assessment_id, target_kind, target_code, decision, delegation_route,
      reason_code, explanation, clause_reference, missing_inputs, created_by
    ) values (
      v_id,
      v_item->>'targetKind',
      v_item->>'targetCode',
      v_item->>'decision',
      v_item->>'delegationRoute',
      v_item->>'reasonCode',
      v_item->>'explanation',
      v_item->>'clauseReference',
      coalesce(v_item->'missingInputs', '[]'::jsonb),
      private.uid()
    );
  end loop;

  perform private.emit_event(
    'fleet.ship.applicability_assessed', 'success', 'ship', p_ship_id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object('assessment_id', v_id, 'context', p_context, 'revision_no', v_rev)
  );

  return v_id;
end;
$$;

GRANT EXECUTE ON FUNCTION ship_applicability_activate(p_assessment_id uuid, p_idempotency_key text, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_applicability_create(p_ship_id uuid, p_context text, p_effective_date date, p_reason text) TO int_compliance;

GRANT SELECT ON TABLE ship_applicability_assessments TO ext_user;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_auditor;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_compliance;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_coordinator;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_manager;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_surveyor;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_viewer;
