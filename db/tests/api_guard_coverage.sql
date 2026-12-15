begin;
set local search_path = public, extensions;
select plan(4);

-- 1. U-01: api.document_version_record_scan must not exist on PostgREST surface
select is(
  (select count(*)::int
     from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'api'
      and p.proname = 'document_version_record_scan'),
  0,
  'U-01: api.document_version_record_scan is removed from api schema'
);

-- 2. Every SECURITY DEFINER function in api schema must pin search_path = ''
select is(
  (select count(*)::int
     from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'api'
      and p.prosecdef is true
      and not exists (
        select 1 from unnest(coalesce(p.proconfig, array[]::text[])) cfg
         where cfg = 'search_path=' or cfg = 'search_path=""'
      )),
  0,
  'S-06: every api SECURITY DEFINER function pins search_path = empty'
);

-- 3. No api function may remain executable by PUBLIC
select is(
  (select count(*)::int
     from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'api'
      and has_function_privilege('public', p.oid, 'EXECUTE')),
  0,
  'S-05: no api function is executable by PUBLIC'
);

-- 4. S-05 / F-06: ship_notation_preview_string and survey_request_window_check enforce ship scope and portal visibility guards
select ok(
  (select pg_get_functiondef(p.oid) ~* 'assert_ship_in_scope|my_offices|ext_can_read_ship'
     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'api' and p.proname = 'ship_notation_preview_string' limit 1)
  and
  (select pg_get_functiondef(p.oid) ~* 'assert_ship_in_scope'
      and pg_get_functiondef(p.oid) ~* 'ext_can_read_ship'
     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'api' and p.proname = 'survey_request_window_check' limit 1),
  'S-05/SR-05/F-06: ship_notation_preview_string and survey_request_window_check enforce ship visibility guards'
);

select * from finish();
rollback;
