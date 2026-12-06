-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION ship_set_classification_society(
    p_ship_id uuid,
    p_field text,
    p_society_code text,
    p_reason text DEFAULT 'Updated vessel classification society'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

REVOKE EXECUTE ON FUNCTION ship_set_classification_society(p_ship_id uuid, p_field text, p_society_code text, p_reason text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION ship_set_classification_society(p_ship_id uuid, p_field text, p_society_code text, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_set_classification_society(p_ship_id uuid, p_field text, p_society_code text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_set_classification_society(p_ship_id uuid, p_field text, p_society_code text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_set_classification_society(p_ship_id uuid, p_field text, p_society_code text, p_reason text) TO int_surveyor;
