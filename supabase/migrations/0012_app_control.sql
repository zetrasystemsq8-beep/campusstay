-- Remote control of the app: force update, grace, announcements, emergency pause. Safe to run more than once.

create table if not exists cs_app_config (
  id text primary key default 'main' check (id = 'main'),
  min_build int not null default 0 check (min_build >= 0),          -- builds below this MUST update
  latest_build int not null default 0 check (latest_build >= 0),     -- builds below this are asked to update
  grace_until timestamptz,                                           -- after this, "asked" becomes "must"
  update_url text check (update_url is null or update_url ~ '^https://'),
  update_notes text check (char_length(update_notes) <= 1000),
  message_id int not null default 0,                                 -- goes up by itself when the message changes
  message_title text check (char_length(message_title) <= 100),
  message_body text check (char_length(message_body) <= 1000),
  message_level text not null default 'info' check (message_level in ('info','warning','critical')),
  message_blocking boolean not null default false,                   -- true = nobody gets into the app
  message_until timestamptz,                                         -- the message switches itself off after this
  updated_at timestamptz not null default now()
);
insert into cs_app_config (id) values ('main') on conflict (id) do nothing;

alter table cs_app_config enable row level security;
drop policy if exists cs_app_config_admin_read on cs_app_config;
create policy cs_app_config_admin_read on cs_app_config for select using (cs_is_admin());
-- Nobody else reads or writes the table directly. The app asks cs_app_status(); admins change it through
-- cs_admin_set_app_config(); and you can always edit it in the Supabase SQL editor.

create or replace function cs_app_config_touch() returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  if new.message_title is distinct from old.message_title or new.message_body is distinct from old.message_body
     or new.message_level is distinct from old.message_level or new.message_blocking is distinct from old.message_blocking then
    new.message_id := old.message_id + 1;  -- a changed message counts as new, so people who dismissed the old one see it
  end if;
  return new;
end $$;
drop trigger if exists trg_app_config_touch on cs_app_config;
create trigger trg_app_config_touch before update on cs_app_config for each row execute function cs_app_config_touch();

-- What the app is told. Public on purpose: it must work before anyone signs in.
create or replace function cs_app_status(p_build int) returns json
language plpgsql stable security definer set search_path = public as $$
declare c cs_app_config%rowtype; v_update text := 'none'; v_msg boolean;
begin
  select * into c from cs_app_config where id = 'main';
  if not found then return json_build_object('update', 'none', 'min_build', 0, 'latest_build', 0, 'message', null); end if;
  if p_build < c.min_build or (p_build < c.latest_build and c.grace_until is not null and now() > c.grace_until) then
    v_update := 'required';
  elsif p_build < c.latest_build then
    v_update := 'optional';
  end if;
  v_msg := c.message_body is not null and char_length(trim(c.message_body)) > 0
           and (c.message_until is null or c.message_until > now());
  return json_build_object(
    'update', v_update, 'min_build', c.min_build, 'latest_build', c.latest_build, 'grace_until', c.grace_until,
    'update_url', c.update_url, 'update_notes', c.update_notes,
    'message', case when v_msg then json_build_object('id', c.message_id, 'title', c.message_title, 'body', c.message_body,
                                                       'level', c.message_level, 'blocking', c.message_blocking) else null end);
end $$;

-- Admins change only the keys they send. An empty text clears a field.
create or replace function cs_admin_set_app_config(p_config jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not cs_is_admin() then raise exception 'forbidden'; end if;
  update cs_app_config set
    min_build        = case when p_config ? 'min_build'        then (p_config->>'min_build')::int else min_build end,
    latest_build     = case when p_config ? 'latest_build'     then (p_config->>'latest_build')::int else latest_build end,
    grace_until      = case when p_config ? 'grace_until'      then nullif(p_config->>'grace_until', '')::timestamptz else grace_until end,
    update_url       = case when p_config ? 'update_url'       then nullif(trim(p_config->>'update_url'), '') else update_url end,
    update_notes     = case when p_config ? 'update_notes'     then nullif(trim(p_config->>'update_notes'), '') else update_notes end,
    message_title    = case when p_config ? 'message_title'    then nullif(trim(p_config->>'message_title'), '') else message_title end,
    message_body     = case when p_config ? 'message_body'     then nullif(trim(p_config->>'message_body'), '') else message_body end,
    message_level    = case when p_config ? 'message_level'    then p_config->>'message_level' else message_level end,
    message_blocking = case when p_config ? 'message_blocking' then (p_config->>'message_blocking')::boolean else message_blocking end,
    message_until    = case when p_config ? 'message_until'    then nullif(p_config->>'message_until', '')::timestamptz else message_until end
  where id = 'main';
  insert into cs_audit_events (actor_id, action, target_type, details)
  values (auth.uid(), 'set_app_config', 'app_config', p_config);
end $$;

revoke all on function cs_app_status, cs_admin_set_app_config from public;
grant execute on function cs_app_status to anon, authenticated;
grant execute on function cs_admin_set_app_config to authenticated;
