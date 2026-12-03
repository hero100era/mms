-- Ensure composite unique constraint exists on survey.survey_line before
-- survey.checklist_entry adds the composite foreign key (alphabetical ordering).
alter table survey.survey_line
  add constraint survey_line_job_id_id_uk unique (job_id, id);
