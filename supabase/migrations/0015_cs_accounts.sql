-- Every CampusStay account is tagged "CS" so CampusStay accounts can be told apart from other apps
-- that share the same login system. Safe to run more than once.

create sequence if not exists cs_account_seq start 1000;

-- A visible code on every CampusStay profile: CS-001000, CS-001001, ...
alter table cs_profiles add column if not exists account_code text;
update cs_profiles set account_code = 'CS-' || lpad(nextval('cs_account_seq')::text, 6, '0') where account_code is null;
alter table cs_profiles alter column account_code set default ('CS-' || lpad(nextval('cs_account_seq')::text, 6, '0'));
alter table cs_profiles alter column account_code set not null;
create unique index if not exists cs_profiles_account_code_key on cs_profiles (account_code);

-- People can edit their own profile, but never their role, suspension, or account code.
create or replace function cs_guard_profile_update() returns trigger language plpgsql as $$
begin
  if not cs_is_admin() then
    new.role := old.role;
    new.is_suspended := old.is_suspended;
    new.account_code := old.account_code;
  end if;
  new.updated_at := now();
  return new;
end $$;

-- A CampusStay profile is made only for sign-ups that come from the CampusStay app.
-- Other apps sharing this login system no longer get one by accident.
create or replace function cs_handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(new.raw_user_meta_data->>'app', '') <> 'campusstay'
     and new.raw_user_meta_data->>'terms_version' is null then
    return new;
  end if;
  insert into cs_profiles (id, role, full_name, terms_version, terms_accepted_at)
  values (new.id,
    case new.raw_user_meta_data->>'role' when 'landlord' then 'landlord'::cs_user_role
                                         when 'agent' then 'agent'::cs_user_role
                                         else 'student'::cs_user_role end,
    left(coalesce(new.raw_user_meta_data->>'full_name', ''), 100),
    left(new.raw_user_meta_data->>'terms_version', 20),
    case when new.raw_user_meta_data->>'terms_version' is not null then now() end)
  on conflict (id) do nothing;
  return new;
end $$;

-- Someone who already had a login from another app and now opens CampusStay gets their CS profile here.
create or replace function cs_ensure_profile(p_role text default 'student', p_name text default null, p_terms text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  insert into cs_profiles (id, role, full_name, terms_version, terms_accepted_at)
  values (auth.uid(),
    case p_role when 'landlord' then 'landlord'::cs_user_role when 'agent' then 'agent'::cs_user_role else 'student'::cs_user_role end,
    left(coalesce(p_name, ''), 100), left(p_terms, 20), case when p_terms is not null then now() end)
  on conflict (id) do nothing;
end $$;

revoke all on function cs_ensure_profile from public, anon;
grant execute on function cs_ensure_profile to authenticated;
