-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION is_valid_imo_number(
    p_imo text
)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  select p_imo ~ '^[0-9]{7}$'
     and (
       (
         substring(p_imo, 1, 1)::int * 7
         + substring(p_imo, 2, 1)::int * 6
         + substring(p_imo, 3, 1)::int * 5
         + substring(p_imo, 4, 1)::int * 4
         + substring(p_imo, 5, 1)::int * 3
         + substring(p_imo, 6, 1)::int * 2
       ) % 10
     ) = substring(p_imo, 7, 1)::int;
$$;

CREATE OR REPLACE FUNCTION my_admin_org_ids()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(array_agg(m.org_id), '{}')
    from iam.org_membership m
   where m.user_id = private.uid()
     and m.revoked_at is null
     and m.valid @> now()
     and m.member_role = 'org_admin';
$$;

CREATE OR REPLACE FUNCTION org_active_member_count(
    p_org_id uuid
)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.caller_role() = 'web_anon' then null::integer
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::integer
    else (
      select count(*)::integer
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
    )
  end;
$$;

CREATE OR REPLACE FUNCTION org_admin_email(
    p_org_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.caller_role() = 'web_anon' then null::text
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::text
    else (
      select coalesce(m.work_email, u.email)
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.member_role = 'org_admin'
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
       limit 1
    )
  end;
$$;

CREATE OR REPLACE FUNCTION org_admin_name(
    p_org_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.caller_role() = 'web_anon' then null::text
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::text
    else (
      select u.display_name
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.member_role = 'org_admin'
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
       limit 1
    )
  end;
$$;

CREATE OR REPLACE FUNCTION org_admin_user_id(
    p_org_id uuid
)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.caller_role() = 'web_anon' then null::uuid
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::uuid
    else (
      select m.user_id
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.member_role = 'org_admin'
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
       limit 1
    )
  end;
$$;

CREATE OR REPLACE FUNCTION shares_active_org(
    p_user_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from iam.org_membership m
     where m.user_id = p_user_id
       and m.revoked_at is null
       and m.valid @> now()
       and m.org_id = any (private.my_org_ids())
  );
$$;

REVOKE EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_admin_org_ids() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO ext_user;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_auditor;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_compliance;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_finance;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_hr;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_manager;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_viewer;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO ext_user;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_finance;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_hr;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_manager;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_viewer;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_viewer;

-- ===== schema: party  (pgschema 1.14.1) =====

set local search_path = party;

CREATE TABLE IF NOT EXISTS organization_address (
    id uuid DEFAULT uuidv7(),
    org_id uuid NOT NULL,
    address_type text NOT NULL,
    address_line_1 text NOT NULL,
    address_line_2 text,
    city text NOT NULL,
    state_province text,
    postal_code text,
    country_code varchar(3) NOT NULL,
    is_primary boolean DEFAULT false NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT organization_address_pkey PRIMARY KEY (id),
    CONSTRAINT organization_address_org_id_uk UNIQUE (org_id, id),
    CONSTRAINT organization_address_org_fk FOREIGN KEY (org_id) REFERENCES organization (id),
    CONSTRAINT organization_address_city_ck CHECK (btrim(city) <> ''::text),
    CONSTRAINT organization_address_line1_ck CHECK (btrim(address_line_1) <> ''::text),
    CONSTRAINT organization_address_type_ck CHECK (address_type IN ('registered'::text, 'operations'::text, 'billing'::text)),
    CONSTRAINT organization_address_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid))
);

CREATE INDEX IF NOT EXISTS organization_address_org_ix ON organization_address (org_id);

CREATE UNIQUE INDEX IF NOT EXISTS organization_address_primary_uk ON organization_address (org_id, address_type) WHERE (is_primary AND upper_inf(valid));

ALTER TABLE organization_address ENABLE ROW LEVEL SECURITY;

CREATE POLICY organization_address_ext_read ON organization_address FOR SELECT TO ext_user USING (org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[]));

CREATE POLICY organization_address_staff_read ON organization_address FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

ALTER TABLE organization_address
ADD CONSTRAINT organization_address_country_fk FOREIGN KEY (country_code) REFERENCES core.flag (code);

CREATE OR REPLACE TRIGGER organization_address_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON organization_address
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER organization_address_stamp
    BEFORE INSERT OR UPDATE ON organization_address
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE organization
ADD COLUMN imo_company_number text CONSTRAINT organization_imo_company_ck CHECK (imo_company_number IS NULL OR private.is_valid_imo_number(imo_company_number));

ALTER TABLE organization
ADD COLUMN primary_email text CONSTRAINT organization_primary_email_lower_ck CHECK (primary_email IS NULL OR primary_email = lower(primary_email));

ALTER TABLE organization
ADD COLUMN billing_email text CONSTRAINT organization_billing_email_lower_ck CHECK (billing_email IS NULL OR billing_email = lower(billing_email));

ALTER TABLE organization ADD COLUMN primary_phone text;

ALTER TABLE organization ADD COLUMN emergency_phone_24h text;

ALTER TABLE organization ADD COLUMN website text;

ALTER TABLE organization ADD COLUMN registration_no text;

ALTER TABLE organization ADD COLUMN tax_id text;



GRANT SELECT ON TABLE organization_address TO ext_user;

GRANT SELECT ON TABLE organization_address TO int_auditor;

GRANT SELECT ON TABLE organization_address TO int_compliance;

GRANT SELECT ON TABLE organization_address TO int_coordinator;

GRANT SELECT ON TABLE organization_address TO int_finance;

GRANT SELECT ON TABLE organization_address TO int_hr;

GRANT SELECT ON TABLE organization_address TO int_manager;

GRANT SELECT ON TABLE organization_address TO int_surveyor;

GRANT SELECT ON TABLE organization_address TO int_sysadmin;

GRANT SELECT ON TABLE organization_address TO int_viewer;

-- ===== schema: iam  (pgschema 1.14.1) =====

set local search_path = iam;

CREATE TABLE IF NOT EXISTS user_contact (
    user_id uuid,
    user_kind text DEFAULT 'external' NOT NULL,
    salutation text,
    mobile_phone text,
    alternate_phone text,
    timezone text DEFAULT 'UTC' NOT NULL,
    mailing_address_line_1 text,
    mailing_address_line_2 text,
    mailing_city text,
    mailing_state_province text,
    mailing_postal_code text,
    mailing_country_code varchar(3),
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT user_contact_pkey PRIMARY KEY (user_id),
    CONSTRAINT user_contact_timezone_ck CHECK (btrim(timezone) <> ''::text),
    CONSTRAINT user_contact_user_kind_ck CHECK (user_kind = 'external'::text)
);

ALTER TABLE user_contact ENABLE ROW LEVEL SECURITY;

CREATE POLICY user_contact_ext_read ON user_contact FOR SELECT TO ext_user USING ((user_id = private.uid()) OR private.shares_active_org(user_id));

CREATE POLICY user_contact_staff_read ON user_contact FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_manager, int_surveyor, int_sysadmin USING (true);

ALTER TABLE user_contact
ADD CONSTRAINT user_contact_country_fk FOREIGN KEY (mailing_country_code) REFERENCES core.flag (code);

ALTER TABLE user_contact
ADD CONSTRAINT user_contact_user_fk FOREIGN KEY (user_id, user_kind) REFERENCES app_user (id, kind);

CREATE OR REPLACE TRIGGER user_contact_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON user_contact
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER user_contact_stamp
    BEFORE INSERT OR UPDATE ON user_contact
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE org_membership
ADD COLUMN maritime_designation text DEFAULT 'general' NOT NULL CONSTRAINT org_membership_designation_ck CHECK (maritime_designation IN ('dpa'::text, 'alternate_dpa'::text, 'cso'::text, 'technical_superintendent'::text, 'marine_superintendent'::text, 'fleet_manager'::text, 'port_agent'::text, 'crew_mlc_manager'::text, 'finance_billing'::text, 'authorized_signatory'::text, 'general'::text));

ALTER TABLE org_membership ADD COLUMN job_title text;

ALTER TABLE org_membership ADD COLUMN department text;

ALTER TABLE org_membership
ADD COLUMN work_email text CONSTRAINT org_membership_work_email_lower_ck CHECK (work_email IS NULL OR work_email = lower(work_email));

ALTER TABLE org_membership ADD COLUMN work_phone text;

ALTER TABLE org_membership ADD COLUMN emergency_phone_24h text;

ALTER TABLE org_membership ADD COLUMN office_address_id uuid;

ALTER TABLE org_membership ADD COLUMN based_port_code text;

ALTER TABLE org_membership ADD COLUMN is_primary_contact boolean DEFAULT false NOT NULL;

ALTER TABLE org_membership ADD COLUMN notify_survey_updates boolean DEFAULT true NOT NULL;

ALTER TABLE org_membership ADD COLUMN notify_certificate_alerts boolean DEFAULT true NOT NULL;

ALTER TABLE org_membership ADD COLUMN notify_billing boolean DEFAULT false NOT NULL;

ALTER TABLE org_membership ADD COLUMN authorization_ref text;

ALTER TABLE iam.org_membership
ADD CONSTRAINT org_membership_office_address_fk FOREIGN KEY (org_id, office_address_id) REFERENCES party.organization_address (org_id, id) NOT VALID;

ALTER TABLE iam.org_membership VALIDATE CONSTRAINT org_membership_office_address_fk;

ALTER TABLE org_membership
ADD CONSTRAINT org_membership_single_admin_ex EXCLUDE USING gist (org_id WITH =, valid WITH &&) WHERE (member_role = 'org_admin'::text AND revoked_at IS NULL);





GRANT SELECT ON TABLE user_contact TO ext_user;

GRANT SELECT ON TABLE user_contact TO int_auditor;

GRANT SELECT ON TABLE user_contact TO int_compliance;

GRANT SELECT ON TABLE user_contact TO int_coordinator;

GRANT SELECT ON TABLE user_contact TO int_manager;

GRANT SELECT ON TABLE user_contact TO int_surveyor;

GRANT SELECT ON TABLE user_contact TO int_sysadmin;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION external_user_memberships(
    p_user_id uuid DEFAULT NULL
)
RETURNS TABLE(membership_id uuid, user_id uuid, org_id uuid, org_name text, member_role text, maritime_designation text, is_primary_contact boolean, granted_at timestamptz)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
begin
  if v_role not in ('int_coordinator', 'int_manager', 'int_compliance', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  return query
  select m.id as membership_id,
         m.user_id,
         m.org_id,
         o.name as org_name,
         m.member_role,
         m.maritime_designation,
         m.is_primary_contact,
         lower(m.valid) as granted_at
    from iam.org_membership m
    join party.organization o on o.id = m.org_id
   where m.revoked_at is null
     and m.valid @> now()
     and (p_user_id is null or m.user_id = p_user_id)
     and (
       v_role in ('int_compliance', 'int_sysadmin')
       or coalesce((select s.is_global from private.my_scope() s), false)
       or o.responsible_office_unit_id = any (private.my_units())
       or o.responsible_office_unit_id = any (private.my_offices())
     )
   order by o.name asc;
end;
$$;

CREATE OR REPLACE FUNCTION my_contact()
RETURNS TABLE(user_id uuid, email text, display_name text, kind text, status text, preferred_locale text, salutation text, mobile_phone text, alternate_phone text, timezone text, mailing_address_line_1 text, mailing_address_line_2 text, mailing_city text, mailing_state_province text, mailing_postal_code text, mailing_country_code varchar)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select u.id as user_id,
         u.email,
         u.display_name,
         u.kind,
         u.status,
         u.preferred_locale,
         c.salutation,
         c.mobile_phone,
         c.alternate_phone,
         coalesce(c.timezone, 'UTC') as timezone,
         c.mailing_address_line_1,
         c.mailing_address_line_2,
         c.mailing_city,
         c.mailing_state_province,
         c.mailing_postal_code,
         c.mailing_country_code
    from iam.app_user u
    left join iam.user_contact c on c.user_id = u.id
   where u.id = private.uid();
$$;

CREATE OR REPLACE FUNCTION my_contact_update(
    p_display_name text DEFAULT NULL,
    p_preferred_locale text DEFAULT NULL,
    p_salutation text DEFAULT NULL,
    p_mobile_phone text DEFAULT NULL,
    p_alternate_phone text DEFAULT NULL,
    p_timezone text DEFAULT 'UTC',
    p_mailing_address_line_1 text DEFAULT NULL,
    p_mailing_address_line_2 text DEFAULT NULL,
    p_mailing_city text DEFAULT NULL,
    p_mailing_state_province text DEFAULT NULL,
    p_mailing_postal_code text DEFAULT NULL,
    p_mailing_country_code text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_user iam.app_user;
  v_display_name text;
  v_locale text;
  v_salutation text := left(nullif(btrim(p_salutation), ''), 30);
  v_mobile text := left(nullif(btrim(p_mobile_phone), ''), 40);
  v_alt text := left(nullif(btrim(p_alternate_phone), ''), 40);
  v_tz text := coalesce(left(nullif(btrim(p_timezone), ''), 64), 'UTC');
  v_line1 text := left(nullif(btrim(p_mailing_address_line_1), ''), 200);
  v_line2 text := left(nullif(btrim(p_mailing_address_line_2), ''), 200);
  v_city text := left(nullif(btrim(p_mailing_city), ''), 120);
  v_state text := left(nullif(btrim(p_mailing_state_province), ''), 120);
  v_postal text := left(nullif(btrim(p_mailing_postal_code), ''), 40);
  v_country varchar(3) := nullif(upper(btrim(p_mailing_country_code)), '')::varchar(3);
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;

  select * into v_user from iam.app_user where id = v_uid for update;
  if not found then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;
  if v_user.kind <> 'external' then
    raise exception 'external_user_required' using errcode = '42501';
  end if;

  v_display_name := coalesce(nullif(left(btrim(p_display_name), 100), ''), v_user.display_name);
  v_locale := coalesce(nullif(lower(btrim(p_preferred_locale)), ''), v_user.preferred_locale);
  if v_locale not in ('en', 'zh') then
    raise exception 'invalid_locale' using errcode = '22023';
  end if;

  if v_country is not null and not exists (
    select 1 from core.flag where code = v_country and is_active is true
  ) then
    raise exception 'country_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context('Updated personal contact profile');

  update iam.app_user
     set display_name = v_display_name,
         preferred_locale = v_locale,
         updated_by = v_uid
   where id = v_uid;

  insert into iam.user_contact (
    user_id, user_kind, salutation, mobile_phone, alternate_phone, timezone,
    mailing_address_line_1, mailing_address_line_2, mailing_city,
    mailing_state_province, mailing_postal_code, mailing_country_code,
    created_by, updated_by
  ) values (
    v_uid, 'external', v_salutation, v_mobile, v_alt, v_tz,
    v_line1, v_line2, v_city, v_state, v_postal, v_country,
    v_uid, v_uid
  )
  on conflict (user_id) do update
    set salutation = excluded.salutation,
        mobile_phone = excluded.mobile_phone,
        alternate_phone = excluded.alternate_phone,
        timezone = excluded.timezone,
        mailing_address_line_1 = excluded.mailing_address_line_1,
        mailing_address_line_2 = excluded.mailing_address_line_2,
        mailing_city = excluded.mailing_city,
        mailing_state_province = excluded.mailing_state_province,
        mailing_postal_code = excluded.mailing_postal_code,
        mailing_country_code = excluded.mailing_country_code,
        updated_by = v_uid;

  perform private.emit_event(
    'auth.user_contact.updated', 'success', 'app_user', v_uid, null, 'Updated personal contact profile',
    jsonb_build_object('timezone', v_tz, 'preferred_locale', v_locale)
  );
end;
$$;

CREATE OR REPLACE FUNCTION my_organizations()
RETURNS TABLE(org_id uuid, org_name text, org_type text, status text, member_role text, maritime_designation text, is_primary_contact boolean, responsible_office_unit_id uuid, responsible_office_unit_name text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select o.id as org_id,
         o.name as org_name,
         o.org_type,
         o.status,
         m.member_role,
         m.maritime_designation,
         m.is_primary_contact,
         o.responsible_office_unit_id,
         private.org_unit_name(o.responsible_office_unit_id) as responsible_office_unit_name
    from iam.org_membership m
    join party.organization o on o.id = m.org_id
   where m.user_id = private.uid()
     and m.revoked_at is null
     and m.valid @> now()
     and o.status = 'active'
   order by
     case m.member_role when 'org_admin' then 0 when 'requester' then 1 else 2 end,
     o.name asc;
$$;

CREATE OR REPLACE FUNCTION org_admin_transfer(
    p_org_id uuid,
    p_new_admin_user_id uuid,
    p_keep_previous_as_requester boolean DEFAULT true,
    p_authorization_ref text DEFAULT NULL,
    p_reason text DEFAULT 'Transferred company org_admin'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_org party.organization;
  v_target_user iam.app_user;
  v_old_admin iam.org_membership;
  v_existing_target iam.org_membership;
  v_new_admin_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Transferred company org_admin');
  v_auth_ref text := left(nullif(btrim(p_authorization_ref), ''), 120);
begin
  select * into v_org from party.organization where id = p_org_id and status = 'active' for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif v_role = 'int_coordinator' then
    perform private.assert_authority('iam.external_user.create');
    perform private.assert_in_scope(v_org.responsible_office_unit_id);
  elsif v_role = 'int_sysadmin' then
    null;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_target_user
    from iam.app_user
   where id = p_new_admin_user_id
     and kind = 'external'
     and status in ('active', 'invited')
   for update;
  if not found then
    raise exception 'external_user_not_found' using errcode = 'P0002';
  end if;

  select * into v_old_admin
    from iam.org_membership
   where org_id = p_org_id
     and member_role = 'org_admin'
     and revoked_at is null
     and valid @> now()
   for update;

  if found and v_old_admin.user_id = p_new_admin_user_id then
    raise exception 'user_already_org_admin' using errcode = '22023';
  end if;

  select * into v_existing_target
    from iam.org_membership
   where org_id = p_org_id
     and user_id = p_new_admin_user_id
     and revoked_at is null
     and valid @> now()
   for update;

  if v_role = 'ext_user' and (not found or v_target_user.status <> 'active') then
    raise exception 'target_must_be_active_org_member' using errcode = '42501';
  end if;

  perform private.set_change_context(v_reason, p_org_id);

  if v_old_admin.id is not null then
    update iam.org_membership
       set revoked_at = now(),
           revoked_by = private.uid(),
           is_primary_contact = false
     where id = v_old_admin.id;

    if coalesce(p_keep_previous_as_requester, true) then
      insert into iam.org_membership (
        user_id, user_kind, org_id, member_role, maritime_designation,
        job_title, department, work_email, work_phone, emergency_phone_24h,
        office_address_id, based_port_code, is_primary_contact,
        notify_survey_updates, notify_certificate_alerts, notify_billing,
        granted_by
      ) values (
        v_old_admin.user_id, 'external', p_org_id, 'requester', v_old_admin.maritime_designation,
        v_old_admin.job_title, v_old_admin.department, v_old_admin.work_email, v_old_admin.work_phone, v_old_admin.emergency_phone_24h,
        v_old_admin.office_address_id, v_old_admin.based_port_code, v_old_admin.is_primary_contact,
        v_old_admin.notify_survey_updates, v_old_admin.notify_certificate_alerts, v_old_admin.notify_billing,
        private.uid()
      );
    end if;
  end if;

  if v_existing_target.id is not null then
    update iam.org_membership
       set revoked_at = now(),
           revoked_by = private.uid(),
           is_primary_contact = false
     where id = v_existing_target.id;

    insert into iam.org_membership (
      user_id, user_kind, org_id, member_role, maritime_designation,
      job_title, department, work_email, work_phone, emergency_phone_24h,
      office_address_id, based_port_code, is_primary_contact,
      notify_survey_updates, notify_certificate_alerts, notify_billing,
      authorization_ref, granted_by
    ) values (
      p_new_admin_user_id, 'external', p_org_id, 'org_admin', v_existing_target.maritime_designation,
      v_existing_target.job_title, v_existing_target.department, v_existing_target.work_email,
      v_existing_target.work_phone, v_existing_target.emergency_phone_24h,
      v_existing_target.office_address_id, v_existing_target.based_port_code, v_existing_target.is_primary_contact,
      v_existing_target.notify_survey_updates, v_existing_target.notify_certificate_alerts, v_existing_target.notify_billing,
      coalesce(v_auth_ref, v_existing_target.authorization_ref), private.uid()
    ) returning id into v_new_admin_id;
  else
    insert into iam.org_membership (
      user_id, user_kind, org_id, member_role, maritime_designation,
      authorization_ref, granted_by
    ) values (
      p_new_admin_user_id, 'external', p_org_id, 'org_admin', 'authorized_signatory',
      v_auth_ref, private.uid()
    ) returning id into v_new_admin_id;
  end if;

  perform private.emit_event(
    'auth.org_admin.transferred',
    'success',
    'org_membership',
    v_new_admin_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'org_id', p_org_id,
      'previous_admin_user_id', v_old_admin.user_id,
      'new_admin_user_id', p_new_admin_user_id,
      'keep_previous_as_requester', coalesce(p_keep_previous_as_requester, true),
      'authorization_ref', v_auth_ref
    )
  );

  return v_new_admin_id;
end;
$$;

CREATE OR REPLACE FUNCTION org_member_invite(
    p_org_id uuid,
    p_email text,
    p_display_name text,
    p_member_role text,
    p_maritime_designation text DEFAULT 'general',
    p_job_title text DEFAULT NULL,
    p_department text DEFAULT NULL,
    p_work_email text DEFAULT NULL,
    p_work_phone text DEFAULT NULL,
    p_emergency_phone_24h text DEFAULT NULL,
    p_mobile_phone text DEFAULT NULL,
    p_salutation text DEFAULT NULL,
    p_timezone text DEFAULT 'UTC',
    p_office_address_id uuid DEFAULT NULL,
    p_based_port_code text DEFAULT NULL,
    p_is_primary_contact boolean DEFAULT false,
    p_notify_survey_updates boolean DEFAULT true,
    p_notify_certificate_alerts boolean DEFAULT true,
    p_notify_billing boolean DEFAULT false,
    p_authorization_ref text DEFAULT NULL,
    p_reason text DEFAULT 'Added organization external user'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_org party.organization;
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_display_name text := left(btrim(coalesce(p_display_name, '')), 100);
  v_member_role text := lower(btrim(coalesce(p_member_role, '')));
  v_designation text := coalesce(nullif(lower(btrim(p_maritime_designation)), ''), 'general');
  v_work_email text := nullif(lower(btrim(p_work_email)), '');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Added organization external user');
  v_user iam.app_user;
  v_user_id uuid;
  v_membership_id uuid;
  v_token text;
  v_expires timestamptz;
begin
  select * into v_org from party.organization where id = p_org_id and status = 'active' for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    if v_member_role = 'org_admin' then
      raise exception 'org_admin_cannot_self_grant_admin' using errcode = '42501';
    end if;
  elsif v_role = 'int_coordinator' then
    perform private.assert_authority('iam.external_user.create');
    perform private.assert_in_scope(v_org.responsible_office_unit_id);
  elsif v_role = 'int_sysadmin' then
    null;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if v_email = '' or v_email not like '%@%' or v_email like '% %' then
    raise exception 'invalid_email' using errcode = '22023';
  end if;
  if v_work_email is not null and (v_work_email not like '%@%' or v_work_email like '% %') then
    raise exception 'invalid_work_email' using errcode = '22023';
  end if;
  if v_display_name = '' then
    raise exception 'display_name_required' using errcode = '22023';
  end if;
  if v_member_role not in ('org_admin', 'requester', 'viewer') then
    raise exception 'invalid_member_role' using errcode = '22023';
  end if;
  if v_designation not in (
    'dpa', 'alternate_dpa', 'cso',
    'technical_superintendent', 'marine_superintendent',
    'fleet_manager', 'port_agent', 'crew_mlc_manager',
    'finance_billing', 'authorized_signatory', 'general'
  ) then
    raise exception 'invalid_maritime_designation' using errcode = '22023';
  end if;

  if p_office_address_id is not null and not exists (
    select 1 from party.organization_address a
     where a.id = p_office_address_id
       and a.org_id = p_org_id
       and a.valid @> now()
  ) then
    raise exception 'organization_address_not_found' using errcode = 'P0002';
  end if;

  if v_member_role = 'org_admin' and exists (
    select 1 from iam.org_membership m
     where m.org_id = p_org_id
       and m.member_role = 'org_admin'
       and m.revoked_at is null
       and m.valid @> now()
  ) then
    raise exception 'org_admin_already_exists' using errcode = '23505';
  end if;

  perform private.set_change_context(v_reason, p_org_id);

  select * into v_user
    from iam.app_user
   where email = v_email
     and kind = 'external'
     and status <> 'deactivated'
   for update;

  if not found then
    insert into iam.app_user (kind, email, display_name, status, created_by)
    values ('external', v_email, v_display_name, 'invited', private.uid())
    returning id into v_user_id;

    insert into iam.user_contact (
      user_id, user_kind, salutation, mobile_phone, timezone, created_by, updated_by
    ) values (
      v_user_id,
      'external',
      left(nullif(btrim(p_salutation), ''), 30),
      left(nullif(btrim(p_mobile_phone), ''), 40),
      coalesce(left(nullif(btrim(p_timezone), ''), 64), 'UTC'),
      private.uid(),
      private.uid()
    );

    v_token := encode(sha256(convert_to(
      gen_random_uuid()::text || gen_random_uuid()::text || clock_timestamp()::text, 'UTF8'
    )), 'hex');
    v_expires := now() + interval '72 hours';

    insert into iam.one_time_token (user_id, purpose, token_hash, expires_at, created_by)
    values (v_user_id, 'invite', sha256(convert_to(v_token, 'UTF8')), v_expires, private.uid());

    insert into core.outbox (kind, payload, status, enqueued_by)
    values (
      'invite_email',
      jsonb_build_object(
        'user_id', v_user_id,
        'email', v_email,
        'display_name', v_display_name,
        'org_id', p_org_id,
        'org_name', v_org.name,
        'token', v_token
      ),
      'pending',
      private.uid()
    );

    perform private.emit_event(
      'auth.user.created', 'success', 'app_user', v_user_id, v_org.responsible_office_unit_id, v_reason,
      jsonb_build_object('email', v_email, 'kind', 'external', 'org_id', p_org_id)
    );
    perform private.emit_event(
      'auth.invite.created', 'success', 'app_user', v_user_id, v_org.responsible_office_unit_id, v_reason,
      jsonb_build_object('expires_at', v_expires, 'org_id', p_org_id)
    );
  else
    v_user_id := v_user.id;
    if exists (
      select 1 from iam.org_membership m
       where m.user_id = v_user_id
         and m.org_id = p_org_id
         and m.revoked_at is null
         and m.valid @> now()
    ) then
      raise exception 'membership_already_exists' using errcode = '23505';
    end if;

    insert into core.outbox (kind, payload, status, enqueued_by)
    values (
      'company_membership_notice',
      jsonb_build_object(
        'user_id', v_user_id,
        'email', v_user.email,
        'display_name', v_user.display_name,
        'org_id', p_org_id,
        'org_name', v_org.name,
        'member_role', v_member_role
      ),
      'pending',
      private.uid()
    );
  end if;

  if coalesce(p_is_primary_contact, false) then
    update iam.org_membership
       set is_primary_contact = false
     where org_id = p_org_id
       and is_primary_contact is true
       and revoked_at is null;
  end if;

  insert into iam.org_membership (
    user_id, user_kind, org_id, member_role, maritime_designation,
    job_title, department, work_email, work_phone, emergency_phone_24h,
    office_address_id, based_port_code, is_primary_contact,
    notify_survey_updates, notify_certificate_alerts, notify_billing,
    authorization_ref, granted_by
  ) values (
    v_user_id,
    'external',
    p_org_id,
    v_member_role,
    v_designation,
    left(nullif(btrim(p_job_title), ''), 120),
    left(nullif(btrim(p_department), ''), 120),
    v_work_email,
    left(nullif(btrim(p_work_phone), ''), 40),
    left(nullif(btrim(p_emergency_phone_24h), ''), 40),
    p_office_address_id,
    left(nullif(upper(btrim(p_based_port_code)), ''), 10),
    coalesce(p_is_primary_contact, false),
    coalesce(p_notify_survey_updates, true),
    coalesce(p_notify_certificate_alerts, true),
    coalesce(p_notify_billing, false),
    left(nullif(btrim(p_authorization_ref), ''), 120),
    private.uid()
  ) returning id into v_membership_id;

  perform private.emit_event(
    'auth.membership.granted',
    'success',
    'org_membership',
    v_membership_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'user_id', v_user_id,
      'org_id', p_org_id,
      'member_role', v_member_role,
      'maritime_designation', v_designation
    )
  );

  return v_membership_id;
end;
$$;

CREATE OR REPLACE FUNCTION org_member_revoke(
    p_membership_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_mem iam.org_membership;
  v_org party.organization;
begin
  select * into v_mem from iam.org_membership where id = p_membership_id and revoked_at is null for update;
  if not found then
    raise exception 'membership_not_found_or_revoked' using errcode = 'P0002';
  end if;

  select * into v_org from party.organization where id = v_mem.org_id for update;

  if v_role = 'ext_user' then
    if not (v_mem.org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    if v_mem.user_id = private.uid() or v_mem.member_role = 'org_admin' then
      raise exception 'cannot_revoke_own_org_admin' using errcode = '42501';
    end if;
  elsif v_role = 'int_coordinator' then
    perform private.assert_authority('iam.external_user.create');
    perform private.assert_in_scope(v_org.responsible_office_unit_id);
  elsif v_role = 'int_sysadmin' then
    null;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(p_reason, v_mem.org_id);

  update iam.org_membership
     set revoked_at = now(),
         revoked_by = private.uid(),
         is_primary_contact = false
   where id = p_membership_id;

  perform private.emit_event(
    'auth.membership.revoked',
    'success',
    'org_membership',
    p_membership_id,
    v_org.responsible_office_unit_id,
    p_reason,
    jsonb_build_object(
      'user_id', v_mem.user_id,
      'org_id', v_mem.org_id,
      'member_role', v_mem.member_role
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION org_member_update(
    p_membership_id uuid,
    p_member_role text DEFAULT NULL,
    p_maritime_designation text DEFAULT NULL,
    p_job_title text DEFAULT NULL,
    p_department text DEFAULT NULL,
    p_work_email text DEFAULT NULL,
    p_work_phone text DEFAULT NULL,
    p_emergency_phone_24h text DEFAULT NULL,
    p_office_address_id uuid DEFAULT NULL,
    p_based_port_code text DEFAULT NULL,
    p_is_primary_contact boolean DEFAULT NULL,
    p_notify_survey_updates boolean DEFAULT NULL,
    p_notify_certificate_alerts boolean DEFAULT NULL,
    p_notify_billing boolean DEFAULT NULL,
    p_authorization_ref text DEFAULT NULL,
    p_reason text DEFAULT 'Updated company member details'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_mem iam.org_membership;
  v_org party.organization;
  v_new_role text;
  v_new_designation text;
  v_work_email text;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated company member details');
begin
  select * into v_mem
    from iam.org_membership
   where id = p_membership_id
     and revoked_at is null
     and valid @> now()
   for update;
  if not found then
    raise exception 'membership_not_found_or_revoked' using errcode = 'P0002';
  end if;

  select * into v_org from party.organization where id = v_mem.org_id for update;

  if v_role = 'ext_user' then
    if not (v_mem.org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif v_role = 'int_coordinator' then
    perform private.assert_authority('iam.external_user.create');
    perform private.assert_in_scope(v_org.responsible_office_unit_id);
  elsif v_role = 'int_sysadmin' then
    null;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  v_new_role := coalesce(nullif(lower(btrim(p_member_role)), ''), v_mem.member_role);
  if v_new_role not in ('org_admin', 'requester', 'viewer') then
    raise exception 'invalid_member_role' using errcode = '22023';
  end if;
  if v_new_role is distinct from v_mem.member_role then
    if v_mem.member_role = 'org_admin' or v_new_role = 'org_admin' then
      raise exception 'use_org_admin_transfer' using errcode = '42501';
    end if;
  end if;

  v_new_designation := coalesce(nullif(lower(btrim(p_maritime_designation)), ''), v_mem.maritime_designation);
  if v_new_designation not in (
    'dpa', 'alternate_dpa', 'cso',
    'technical_superintendent', 'marine_superintendent',
    'fleet_manager', 'port_agent', 'crew_mlc_manager',
    'finance_billing', 'authorized_signatory', 'general'
  ) then
    raise exception 'invalid_maritime_designation' using errcode = '22023';
  end if;

  v_work_email := case
    when p_work_email is null then v_mem.work_email
    else nullif(lower(btrim(p_work_email)), '')
  end;
  if v_work_email is not null and (v_work_email not like '%@%' or v_work_email like '% %') then
    raise exception 'invalid_work_email' using errcode = '22023';
  end if;

  if p_office_address_id is not null and not exists (
    select 1 from party.organization_address a
     where a.id = p_office_address_id
       and a.org_id = v_mem.org_id
       and a.valid @> now()
  ) then
    raise exception 'organization_address_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(v_reason, v_mem.org_id);

  if coalesce(p_is_primary_contact, false) then
    update iam.org_membership
       set is_primary_contact = false
     where org_id = v_mem.org_id
       and is_primary_contact is true
       and revoked_at is null
       and id <> p_membership_id;
  end if;

  update iam.org_membership
     set member_role = v_new_role,
         maritime_designation = v_new_designation,
         job_title = case when p_job_title is null then job_title else left(nullif(btrim(p_job_title), ''), 120) end,
         department = case when p_department is null then department else left(nullif(btrim(p_department), ''), 120) end,
         work_email = v_work_email,
         work_phone = case when p_work_phone is null then work_phone else left(nullif(btrim(p_work_phone), ''), 40) end,
         emergency_phone_24h = case when p_emergency_phone_24h is null then emergency_phone_24h else left(nullif(btrim(p_emergency_phone_24h), ''), 40) end,
         office_address_id = p_office_address_id,
         based_port_code = case when p_based_port_code is null then based_port_code else left(nullif(upper(btrim(p_based_port_code)), ''), 10) end,
         is_primary_contact = coalesce(p_is_primary_contact, is_primary_contact),
         notify_survey_updates = coalesce(p_notify_survey_updates, notify_survey_updates),
         notify_certificate_alerts = coalesce(p_notify_certificate_alerts, notify_certificate_alerts),
         notify_billing = coalesce(p_notify_billing, notify_billing),
         authorization_ref = case when p_authorization_ref is null then authorization_ref else left(nullif(btrim(p_authorization_ref), ''), 120) end
   where id = p_membership_id;

  perform private.emit_event(
    'auth.membership.updated',
    'success',
    'org_membership',
    p_membership_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'user_id', v_mem.user_id,
      'org_id', v_mem.org_id,
      'member_role', v_new_role,
      'maritime_designation', v_new_designation
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION org_members(
    p_org_id uuid
)
RETURNS TABLE(membership_id uuid, org_id uuid, user_id uuid, display_name text, login_email text, user_status text, email_verified_at timestamptz, member_role text, maritime_designation text, job_title text, department text, work_email text, work_phone text, emergency_phone_24h text, office_address_id uuid, based_port_code text, is_primary_contact boolean, notify_survey_updates boolean, notify_certificate_alerts boolean, notify_billing boolean, authorization_ref text, salutation text, mobile_phone text, alternate_phone text, timezone text, granted_at timestamptz, granted_by uuid)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_org party.organization;
begin
  select * into v_org from party.organization where id = p_org_id;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_org_ids())) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor') then
    if not exists (select 1 from private.my_scope() where is_global) then
      if v_org.responsible_office_unit_id is null
         or not (
           v_org.responsible_office_unit_id = any (private.my_units())
           or v_org.responsible_office_unit_id = any (private.my_offices())
         ) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    end if;
  elsif v_role in ('int_compliance', 'int_sysadmin') then
    null;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  return query
  select m.id as membership_id,
         m.org_id,
         m.user_id,
         u.display_name,
         u.email as login_email,
         u.status as user_status,
         u.email_verified_at,
         m.member_role,
         m.maritime_designation,
         m.job_title,
         m.department,
         m.work_email,
         m.work_phone,
         m.emergency_phone_24h,
         m.office_address_id,
         m.based_port_code,
         m.is_primary_contact,
         m.notify_survey_updates,
         m.notify_certificate_alerts,
         m.notify_billing,
         m.authorization_ref,
         c.salutation,
         -- Anti-enumeration: suppress user-owned mobile/alt phone until the user activates their account
         case when u.status = 'active' or v_role <> 'ext_user' then c.mobile_phone else null end as mobile_phone,
         case when u.status = 'active' or v_role <> 'ext_user' then c.alternate_phone else null end as alternate_phone,
         coalesce(c.timezone, 'UTC') as timezone,
         lower(m.valid) as granted_at,
         m.granted_by
    from iam.org_membership m
    join iam.app_user u on u.id = m.user_id
    left join iam.user_contact c on c.user_id = u.id
   where m.org_id = p_org_id
     and m.revoked_at is null
     and m.valid @> now()
   order by
     case m.member_role when 'org_admin' then 0 when 'requester' then 1 else 2 end,
     m.is_primary_contact desc,
     u.display_name asc;
end;
$$;

CREATE OR REPLACE FUNCTION organization_address_remove(
    p_address_id uuid,
    p_reason text DEFAULT 'Removed company address'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_addr party.organization_address;
  v_org party.organization;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Removed company address');
begin
  select * into v_addr from party.organization_address where id = p_address_id and valid @> now() for update;
  if not found then
    raise exception 'organization_address_not_found' using errcode = 'P0002';
  end if;

  select * into v_org from party.organization where id = v_addr.org_id for update;

  if v_role = 'ext_user' then
    if not (v_addr.org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif v_role in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    perform private.assert_not_break_glass('party.organization.update');
    if not private.is_sysadmin() then
      perform private.assert_authority('party.organization.update');
      if v_org.responsible_office_unit_id is not null then
        perform private.assert_in_scope(v_org.responsible_office_unit_id);
      elsif not exists (select 1 from private.my_scope() where is_global) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(v_reason, v_addr.org_id);

  update party.organization_address
     set is_primary = false,
         valid = case
           when isempty(valid) or lower(valid) >= now() then 'empty'::tstzrange
           else tstzrange(lower(valid), now(), '[)')
         end,
         updated_by = private.uid()
   where id = p_address_id;

  perform private.emit_event(
    'party.organization_address.removed',
    'success',
    'organization_address',
    p_address_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object('org_id', v_addr.org_id, 'address_type', v_addr.address_type)
  );
end;
$$;

CREATE OR REPLACE FUNCTION organization_address_upsert(
    p_org_id uuid,
    p_address_type text,
    p_address_line_1 text,
    p_city text,
    p_country_code text,
    p_address_line_2 text DEFAULT NULL,
    p_state_province text DEFAULT NULL,
    p_postal_code text DEFAULT NULL,
    p_is_primary boolean DEFAULT false,
    p_address_id uuid DEFAULT NULL,
    p_reason text DEFAULT 'Updated company address'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_org party.organization;
  v_type text := lower(btrim(coalesce(p_address_type, '')));
  v_line1 text := left(btrim(coalesce(p_address_line_1, '')), 200);
  v_line2 text := left(nullif(btrim(p_address_line_2), ''), 200);
  v_city text := left(btrim(coalesce(p_city, '')), 120);
  v_state text := left(nullif(btrim(p_state_province), ''), 120);
  v_postal text := left(nullif(btrim(p_postal_code), ''), 40);
  v_country text := upper(btrim(coalesce(p_country_code, '')));
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated company address');
  v_id uuid;
begin
  select * into v_org from party.organization where id = p_org_id and status = 'active' for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif v_role in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    perform private.assert_not_break_glass('party.organization.update');
    if not private.is_sysadmin() then
      perform private.assert_authority('party.organization.update');
      if v_org.responsible_office_unit_id is not null then
        perform private.assert_in_scope(v_org.responsible_office_unit_id);
      elsif not exists (select 1 from private.my_scope() where is_global) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if v_type not in ('registered', 'operations', 'billing') then
    raise exception 'invalid_address_type' using errcode = '22023';
  end if;
  if v_line1 = '' then
    raise exception 'address_line_1_required' using errcode = '22023';
  end if;
  if v_city = '' then
    raise exception 'city_required' using errcode = '22023';
  end if;
  if not exists (select 1 from core.flag where code = v_country and is_active is true) then
    raise exception 'country_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(v_reason, p_org_id);

  if coalesce(p_is_primary, false) then
    update party.organization_address
       set is_primary = false,
           updated_by = private.uid()
     where org_id = p_org_id
       and address_type = v_type
       and is_primary is true
       and valid @> now()
       and id is distinct from p_address_id;
  end if;

  if p_address_id is not null then
    update party.organization_address
       set address_type = v_type,
           address_line_1 = v_line1,
           address_line_2 = v_line2,
           city = v_city,
           state_province = v_state,
           postal_code = v_postal,
           country_code = v_country,
           is_primary = coalesce(p_is_primary, false),
           updated_by = private.uid()
     where id = p_address_id
       and org_id = p_org_id
       and valid @> now()
    returning id into v_id;
    if not found then
      raise exception 'organization_address_not_found' using errcode = 'P0002';
    end if;
  else
    insert into party.organization_address (
      org_id, address_type, address_line_1, address_line_2, city,
      state_province, postal_code, country_code, is_primary,
      created_by, updated_by
    ) values (
      p_org_id, v_type, v_line1, v_line2, v_city,
      v_state, v_postal, v_country, coalesce(p_is_primary, false),
      private.uid(), private.uid()
    ) returning id into v_id;
  end if;

  perform private.emit_event(
    'party.organization_address.upserted',
    'success',
    'organization_address',
    v_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object('org_id', p_org_id, 'address_type', v_type, 'country_code', v_country)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION organization_update(
    p_org_id uuid,
    p_name text DEFAULT NULL,
    p_imo_company_number text DEFAULT NULL,
    p_primary_email text DEFAULT NULL,
    p_billing_email text DEFAULT NULL,
    p_primary_phone text DEFAULT NULL,
    p_emergency_phone_24h text DEFAULT NULL,
    p_website text DEFAULT NULL,
    p_registration_no text DEFAULT NULL,
    p_tax_id text DEFAULT NULL,
    p_reason text DEFAULT 'Updated organization contact profile'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated organization contact profile');
  v_org party.organization;
  v_name text;
  v_imo text;
  v_primary_email text;
  v_billing_email text;
  v_primary_phone text;
  v_emergency_phone text;
  v_website text;
  v_registration_no text;
  v_tax_id text;
begin
  select * into v_org from party.organization where id = p_org_id and status = 'active' for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    if p_name is not null and lower(btrim(p_name)) <> lower(btrim(v_org.name)) then
      raise exception 'organization_name_change_requires_staff' using errcode = '42501';
    end if;
    if p_imo_company_number is not null
       and nullif(btrim(p_imo_company_number), '') is distinct from v_org.imo_company_number then
      raise exception 'imo_company_number_change_requires_staff' using errcode = '42501';
    end if;
    v_name := v_org.name;
    v_imo := v_org.imo_company_number;
  elsif v_role in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    perform private.assert_not_break_glass('party.organization.update');
    if not private.is_sysadmin() then
      perform private.assert_authority('party.organization.update');
      if v_org.responsible_office_unit_id is not null then
        perform private.assert_in_scope(v_org.responsible_office_unit_id);
      elsif not exists (select 1 from private.my_scope() where is_global) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    end if;
    v_name := coalesce(nullif(left(btrim(p_name), 200), ''), v_org.name);
    v_imo := case
      when p_imo_company_number is null then v_org.imo_company_number
      else nullif(btrim(p_imo_company_number), '')
    end;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if v_imo is not null and not private.is_valid_imo_number(v_imo) then
    raise exception 'invalid_imo_company_number' using errcode = '22023';
  end if;

  if v_name <> v_org.name and exists (
    select 1 from party.organization o
     where lower(btrim(o.name)) = lower(v_name)
       and o.status = 'active'
       and o.id <> p_org_id
  ) then
    raise exception 'organization_already_exists' using errcode = '23505';
  end if;

  v_primary_email := nullif(lower(btrim(p_primary_email)), '');
  v_billing_email := nullif(lower(btrim(p_billing_email)), '');
  if v_primary_email is not null and (v_primary_email not like '%@%' or v_primary_email like '% %') then
    raise exception 'invalid_email' using errcode = '22023';
  end if;
  if v_billing_email is not null and (v_billing_email not like '%@%' or v_billing_email like '% %') then
    raise exception 'invalid_email' using errcode = '22023';
  end if;

  v_primary_phone := left(nullif(btrim(p_primary_phone), ''), 40);
  v_emergency_phone := left(nullif(btrim(p_emergency_phone_24h), ''), 40);
  v_website := left(nullif(btrim(p_website), ''), 200);
  v_registration_no := left(nullif(btrim(p_registration_no), ''), 80);
  v_tax_id := left(nullif(btrim(p_tax_id), ''), 80);

  perform private.set_change_context(v_reason, p_org_id);

  update party.organization
     set name = v_name,
         imo_company_number = v_imo,
         primary_email = v_primary_email,
         billing_email = v_billing_email,
         primary_phone = v_primary_phone,
         emergency_phone_24h = v_emergency_phone,
         website = v_website,
         registration_no = v_registration_no,
         tax_id = v_tax_id,
         updated_by = private.uid()
   where id = p_org_id;

  perform private.emit_event(
    'party.organization.updated',
    'success',
    'organization',
    p_org_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'org_name', v_name,
      'imo_company_number', v_imo
    )
  );
end;
$$;

CREATE OR REPLACE VIEW organization_addresses WITH (security_invoker=true) AS
 SELECT a.id,
    a.org_id,
    a.address_type,
    a.address_line_1,
    a.address_line_2,
    a.city,
    a.state_province,
    a.postal_code,
    a.country_code,
    f.fullname AS country_name,
    a.is_primary,
    a.valid,
    a.valid @> now() AS is_current,
    a.created_at,
    a.updated_at
   FROM party.organization_address a
     LEFT JOIN core.flag f ON f.code::text = a.country_code::text;

REVOKE EXECUTE ON FUNCTION external_user_memberships(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_contact() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_contact_update(p_display_name text, p_preferred_locale text, p_salutation text, p_mobile_phone text, p_alternate_phone text, p_timezone text, p_mailing_address_line_1 text, p_mailing_address_line_2 text, p_mailing_city text, p_mailing_state_province text, p_mailing_postal_code text, p_mailing_country_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_organizations() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_admin_transfer(p_org_id uuid, p_new_admin_user_id uuid, p_keep_previous_as_requester boolean, p_authorization_ref text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_member_invite(p_org_id uuid, p_email text, p_display_name text, p_member_role text, p_maritime_designation text, p_job_title text, p_department text, p_work_email text, p_work_phone text, p_emergency_phone_24h text, p_mobile_phone text, p_salutation text, p_timezone text, p_office_address_id uuid, p_based_port_code text, p_is_primary_contact boolean, p_notify_survey_updates boolean, p_notify_certificate_alerts boolean, p_notify_billing boolean, p_authorization_ref text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_member_revoke(p_membership_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_member_update(p_membership_id uuid, p_member_role text, p_maritime_designation text, p_job_title text, p_department text, p_work_email text, p_work_phone text, p_emergency_phone_24h text, p_office_address_id uuid, p_based_port_code text, p_is_primary_contact boolean, p_notify_survey_updates boolean, p_notify_certificate_alerts boolean, p_notify_billing boolean, p_authorization_ref text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_members(p_org_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION organization_address_remove(p_address_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION organization_address_upsert(p_org_id uuid, p_address_type text, p_address_line_1 text, p_city text, p_country_code text, p_address_line_2 text, p_state_province text, p_postal_code text, p_is_primary boolean, p_address_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION organization_update(p_org_id uuid, p_name text, p_imo_company_number text, p_primary_email text, p_billing_email text, p_primary_phone text, p_emergency_phone_24h text, p_website text, p_registration_no text, p_tax_id text, p_reason text) FROM PUBLIC;

CREATE OR REPLACE VIEW organizations WITH (security_invoker=true) AS
 SELECT id,
    name,
    org_type,
    status,
    responsible_office_unit_id,
    private.org_unit_name(responsible_office_unit_id) AS responsible_office_unit_name,
    imo_company_number,
    primary_email,
    billing_email,
    primary_phone,
    emergency_phone_24h,
    website,
    registration_no,
    tax_id,
    private.org_active_member_count(id) AS active_member_count,
    private.org_admin_user_id(id) AS org_admin_user_id,
    private.org_admin_name(id) AS org_admin_name,
    private.org_admin_email(id) AS org_admin_email
   FROM party.organization o;

GRANT EXECUTE ON FUNCTION external_user_memberships(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION external_user_memberships(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION external_user_memberships(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION external_user_memberships(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_contact() TO ext_user;

GRANT EXECUTE ON FUNCTION my_contact() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_contact() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_contact() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_contact() TO int_finance;

GRANT EXECUTE ON FUNCTION my_contact() TO int_hr;

GRANT EXECUTE ON FUNCTION my_contact() TO int_manager;

GRANT EXECUTE ON FUNCTION my_contact() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_contact() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_contact() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_contact_update(p_display_name text, p_preferred_locale text, p_salutation text, p_mobile_phone text, p_alternate_phone text, p_timezone text, p_mailing_address_line_1 text, p_mailing_address_line_2 text, p_mailing_city text, p_mailing_state_province text, p_mailing_postal_code text, p_mailing_country_code text) TO ext_user;

GRANT EXECUTE ON FUNCTION my_organizations() TO ext_user;

GRANT EXECUTE ON FUNCTION org_admin_transfer(p_org_id uuid, p_new_admin_user_id uuid, p_keep_previous_as_requester boolean, p_authorization_ref text, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION org_admin_transfer(p_org_id uuid, p_new_admin_user_id uuid, p_keep_previous_as_requester boolean, p_authorization_ref text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_admin_transfer(p_org_id uuid, p_new_admin_user_id uuid, p_keep_previous_as_requester boolean, p_authorization_ref text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_member_invite(p_org_id uuid, p_email text, p_display_name text, p_member_role text, p_maritime_designation text, p_job_title text, p_department text, p_work_email text, p_work_phone text, p_emergency_phone_24h text, p_mobile_phone text, p_salutation text, p_timezone text, p_office_address_id uuid, p_based_port_code text, p_is_primary_contact boolean, p_notify_survey_updates boolean, p_notify_certificate_alerts boolean, p_notify_billing boolean, p_authorization_ref text, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION org_member_invite(p_org_id uuid, p_email text, p_display_name text, p_member_role text, p_maritime_designation text, p_job_title text, p_department text, p_work_email text, p_work_phone text, p_emergency_phone_24h text, p_mobile_phone text, p_salutation text, p_timezone text, p_office_address_id uuid, p_based_port_code text, p_is_primary_contact boolean, p_notify_survey_updates boolean, p_notify_certificate_alerts boolean, p_notify_billing boolean, p_authorization_ref text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_member_invite(p_org_id uuid, p_email text, p_display_name text, p_member_role text, p_maritime_designation text, p_job_title text, p_department text, p_work_email text, p_work_phone text, p_emergency_phone_24h text, p_mobile_phone text, p_salutation text, p_timezone text, p_office_address_id uuid, p_based_port_code text, p_is_primary_contact boolean, p_notify_survey_updates boolean, p_notify_certificate_alerts boolean, p_notify_billing boolean, p_authorization_ref text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_member_revoke(p_membership_id uuid, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION org_member_revoke(p_membership_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_member_revoke(p_membership_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_member_update(p_membership_id uuid, p_member_role text, p_maritime_designation text, p_job_title text, p_department text, p_work_email text, p_work_phone text, p_emergency_phone_24h text, p_office_address_id uuid, p_based_port_code text, p_is_primary_contact boolean, p_notify_survey_updates boolean, p_notify_certificate_alerts boolean, p_notify_billing boolean, p_authorization_ref text, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION org_member_update(p_membership_id uuid, p_member_role text, p_maritime_designation text, p_job_title text, p_department text, p_work_email text, p_work_phone text, p_emergency_phone_24h text, p_office_address_id uuid, p_based_port_code text, p_is_primary_contact boolean, p_notify_survey_updates boolean, p_notify_certificate_alerts boolean, p_notify_billing boolean, p_authorization_ref text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_member_update(p_membership_id uuid, p_member_role text, p_maritime_designation text, p_job_title text, p_department text, p_work_email text, p_work_phone text, p_emergency_phone_24h text, p_office_address_id uuid, p_based_port_code text, p_is_primary_contact boolean, p_notify_survey_updates boolean, p_notify_certificate_alerts boolean, p_notify_billing boolean, p_authorization_ref text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_members(p_org_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION org_members(p_org_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_members(p_org_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_members(p_org_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_members(p_org_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_members(p_org_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_members(p_org_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION organization_address_remove(p_address_id uuid, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION organization_address_remove(p_address_id uuid, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION organization_address_remove(p_address_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION organization_address_remove(p_address_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION organization_address_remove(p_address_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION organization_address_remove(p_address_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION organization_address_upsert(p_org_id uuid, p_address_type text, p_address_line_1 text, p_city text, p_country_code text, p_address_line_2 text, p_state_province text, p_postal_code text, p_is_primary boolean, p_address_id uuid, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION organization_address_upsert(p_org_id uuid, p_address_type text, p_address_line_1 text, p_city text, p_country_code text, p_address_line_2 text, p_state_province text, p_postal_code text, p_is_primary boolean, p_address_id uuid, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION organization_address_upsert(p_org_id uuid, p_address_type text, p_address_line_1 text, p_city text, p_country_code text, p_address_line_2 text, p_state_province text, p_postal_code text, p_is_primary boolean, p_address_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION organization_address_upsert(p_org_id uuid, p_address_type text, p_address_line_1 text, p_city text, p_country_code text, p_address_line_2 text, p_state_province text, p_postal_code text, p_is_primary boolean, p_address_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION organization_address_upsert(p_org_id uuid, p_address_type text, p_address_line_1 text, p_city text, p_country_code text, p_address_line_2 text, p_state_province text, p_postal_code text, p_is_primary boolean, p_address_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION organization_address_upsert(p_org_id uuid, p_address_type text, p_address_line_1 text, p_city text, p_country_code text, p_address_line_2 text, p_state_province text, p_postal_code text, p_is_primary boolean, p_address_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION organization_update(p_org_id uuid, p_name text, p_imo_company_number text, p_primary_email text, p_billing_email text, p_primary_phone text, p_emergency_phone_24h text, p_website text, p_registration_no text, p_tax_id text, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION organization_update(p_org_id uuid, p_name text, p_imo_company_number text, p_primary_email text, p_billing_email text, p_primary_phone text, p_emergency_phone_24h text, p_website text, p_registration_no text, p_tax_id text, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION organization_update(p_org_id uuid, p_name text, p_imo_company_number text, p_primary_email text, p_billing_email text, p_primary_phone text, p_emergency_phone_24h text, p_website text, p_registration_no text, p_tax_id text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION organization_update(p_org_id uuid, p_name text, p_imo_company_number text, p_primary_email text, p_billing_email text, p_primary_phone text, p_emergency_phone_24h text, p_website text, p_registration_no text, p_tax_id text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION organization_update(p_org_id uuid, p_name text, p_imo_company_number text, p_primary_email text, p_billing_email text, p_primary_phone text, p_emergency_phone_24h text, p_website text, p_registration_no text, p_tax_id text, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION organization_update(p_org_id uuid, p_name text, p_imo_company_number text, p_primary_email text, p_billing_email text, p_primary_phone text, p_emergency_phone_24h text, p_website text, p_registration_no text, p_tax_id text, p_reason text) TO int_sysadmin;

GRANT SELECT ON TABLE organization_addresses TO ext_user;

GRANT SELECT ON TABLE organization_addresses TO int_auditor;

GRANT SELECT ON TABLE organization_addresses TO int_compliance;

GRANT SELECT ON TABLE organization_addresses TO int_coordinator;

GRANT SELECT ON TABLE organization_addresses TO int_finance;

GRANT SELECT ON TABLE organization_addresses TO int_hr;

GRANT SELECT ON TABLE organization_addresses TO int_manager;

GRANT SELECT ON TABLE organization_addresses TO int_surveyor;

GRANT SELECT ON TABLE organization_addresses TO int_sysadmin;

GRANT SELECT ON TABLE organization_addresses TO int_viewer;
