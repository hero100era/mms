-- Idempotent data cleanup: replace legacy 'MMS' society references with the configured own society and remove 'MMS'.
do $$
declare
  v_own varchar(20) := private.own_society_code();
begin
  if not exists (select 1 from core.classification_society where code = 'MMS') then
    return;
  end if;

  if v_own = 'MMS' then
    update core.classification_society set is_own_society = false where code = 'MMS';
    update core.classification_society set is_own_society = true where code = 'RINA';
    v_own := private.own_society_code();
  end if;

  perform private.set_change_context('Remove invalid MMS classification society');

  if exists (
    select 1 from fleet.ship
     where classed_by = 'MMS' or previous_society = 'MMS' or dual_class = 'MMS'
  ) then
    update fleet.ship
       set classed_by = case when classed_by = 'MMS' then v_own else classed_by end,
           previous_society = case when previous_society = 'MMS' then v_own else previous_society end,
           dual_class = case when dual_class = 'MMS' then v_own else dual_class end
     where classed_by = 'MMS' or previous_society = 'MMS' or dual_class = 'MMS';
  end if;

  if exists (select 1 from fleet.certificate where issuing_society_code = 'MMS') then
    update fleet.certificate
       set issuing_society_code = v_own
     where issuing_society_code = 'MMS';
  end if;

  if exists (select 1 from survey.class_admission_assessment where previous_society = 'MMS') then
    update survey.class_admission_assessment
       set previous_society = v_own
     where previous_society = 'MMS';
  end if;

  delete from core.classification_society where code = 'MMS';
end $$;
