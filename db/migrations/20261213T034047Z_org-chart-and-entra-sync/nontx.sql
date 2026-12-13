CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS checklist_template_version_published_eff_uk ON core.checklist_template_version (report_template_code, effective_from) NULLS NOT DISTINCT WHERE ((status)::text = 'published'::text);

CREATE INDEX CONCURRENTLY IF NOT EXISTS org_unit_active_parent_ix ON core.org_unit (parent_id, unit_type, name) WHERE (active);

CREATE INDEX CONCURRENTLY IF NOT EXISTS org_unit_search_tsv_ix ON core.org_unit USING gin (to_tsvector('simple'::regconfig, (((COALESCE(code, ''::text) || ' '::text) || COALESCE(name, ''::text)) || ' '::text) || COALESCE(region_code, ''::text))) WHERE (active);

CREATE INDEX CONCURRENTLY IF NOT EXISTS app_user_internal_search_tsv_ix ON iam.app_user USING gin (to_tsvector('simple'::regconfig, (COALESCE(display_name, ''::text) || ' '::text) || COALESCE(email, ''::text))) WHERE (kind = 'internal'::text) AND (status IN ('active'::text, 'invited'::text));

CREATE INDEX CONCURRENTLY IF NOT EXISTS staff_position_active_mgr_ix ON iam.staff_position (line_manager_id, user_id) WHERE (line_manager_id IS NOT NULL) AND (NOT isempty(valid));

CREATE INDEX CONCURRENTLY IF NOT EXISTS staff_position_active_unit_ix ON iam.staff_position (unit_id, user_id) WHERE (NOT isempty(valid));
