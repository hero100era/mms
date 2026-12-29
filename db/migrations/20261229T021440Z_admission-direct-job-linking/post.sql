-- Idempotent backfill: link existing non-cancelled survey lines (e.g. OCC-TOCA, OCC-COF)
-- on direct local-office jobs to matching unlinked requirements on the ship's latest active
-- approved class admission assessment.
do $$
begin
  perform private.set_change_context('Backfill direct local-office survey line links on active class admission requirements');

  update survey.class_admission_requirement car
     set linked_survey_line_id = matched.survey_line_id,
         status = case when car.status = 'open' then 'in_progress' else car.status end
    from (
      select
        r.id as req_id,
        (
          select sl.id
            from survey.survey_line sl
            join survey.job j on j.id = sl.job_id
           where j.ship_id = a.ship_id
             and j.job_status <> 'cancelled'
             and sl.survey_catalog_id = r.survey_catalog_id
           order by j.created_at desc, sl.created_at desc
           limit 1
        ) as survey_line_id
      from survey.class_admission_requirement r
      join survey.class_admission_assessment a on a.id = r.assessment_id
      where a.status in ('scope_approved', 'interim_issued')
        and a.id = (
          select a2.id
            from survey.class_admission_assessment a2
           where a2.ship_id = a.ship_id
             and a2.status in ('scope_approved', 'interim_issued')
           order by a2.assessment_revision desc
           limit 1
        )
        and r.linked_survey_line_id is null
        and r.survey_catalog_id is not null
        and r.status in ('open', 'in_progress')
    ) matched
   where car.id = matched.req_id
     and matched.survey_line_id is not null;
end $$;
