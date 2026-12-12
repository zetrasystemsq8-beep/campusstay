-- Makes zetra.systems.q8@gmail.com a CampusStay admin.
-- That email must already have signed up in the CampusStay app. If it has not, this stops with a clear message.
-- After it runs, that person must log out and log in again to see the admin screens.
do $$
declare v_id uuid;
begin
  select id into v_id from auth.users where lower(email) = lower('zetra.systems.q8@gmail.com');
  if v_id is null then
    raise exception 'No account with that email yet. Sign up in the CampusStay app with it first, then run this again.';
  end if;
  alter table cs_profiles disable trigger trg_guard_profile;
  insert into cs_profiles (id, role) values (v_id, 'admin')
  on conflict (id) do update set role = 'admin';
  alter table cs_profiles enable trigger trg_guard_profile;
end $$;

select p.account_code, u.email, p.role from cs_profiles p join auth.users u on u.id = p.id where p.role = 'admin';
