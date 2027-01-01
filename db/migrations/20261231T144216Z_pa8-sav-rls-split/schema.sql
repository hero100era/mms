-- ===== schema: pa  (pgschema 1.14.1) =====

set local search_path = pa;

DROP POLICY IF EXISTS sav_select ON survey_attention_verification;

CREATE POLICY sav_ext_select ON survey_attention_verification FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id) OR (EXISTS ( SELECT 1 FROM (letter_item li JOIN letter l ON ((l.id = li.letter_id))) WHERE ((li.id = survey_attention_verification.letter_item_id) AND private.pa_can_read_project(l.project_id)))));

CREATE POLICY sav_staff_select ON survey_attention_verification FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING ((EXISTS ( SELECT 1 FROM (letter_item li JOIN letter l ON ((l.id = li.letter_id))) WHERE ((li.id = survey_attention_verification.letter_item_id) AND private.pa_can_read_project(l.project_id)))) OR (EXISTS ( SELECT 1 FROM fleet.ship s WHERE ((s.id = survey_attention_verification.ship_id) AND (s.responsible_office_unit_id = ANY (private.my_handling_offices()))))));
