-- Push notifications. Safe to run more than once.
create extension if not exists pg_net with schema extensions;

alter table cs_notifications add column if not exists data jsonb not null default '{}';

-- Each phone's Firebase address ----------------------------------------------------------------
create table if not exists cs_device_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references cs_profiles(id) on delete cascade,
  token text not null unique,
  platform text not null default 'android' check (platform in ('android','ios','web')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists cs_device_tokens_user_idx on cs_device_tokens (user_id);
alter table cs_device_tokens enable row level security;
drop policy if exists cs_device_tokens_own_read on cs_device_tokens;
create policy cs_device_tokens_own_read on cs_device_tokens for select using (user_id = auth.uid());
-- Writes go through the two functions below.

create or replace function cs_register_device(p_token text, p_platform text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  if p_token is null or char_length(p_token) not between 20 and 4096 then raise exception 'invalid device token'; end if;
  -- If another person used this phone before, the phone now belongs to whoever is signed in.
  insert into cs_device_tokens (user_id, token, platform) values (auth.uid(), p_token, coalesce(p_platform, 'android'))
  on conflict (token) do update set user_id = auth.uid(), updated_at = now();
end $$;

create or replace function cs_unregister_device(p_token text) returns void
language sql security definer set search_path = public as $$
  delete from cs_device_tokens where token = p_token and user_id = auth.uid();
$$;

-- Where to send, and the shared secret that proves a request came from the database -----------------
create table if not exists cs_push_config (
  id text primary key default 'main' check (id = 'main'),
  url text,
  secret text
);
insert into cs_push_config (id) values ('main') on conflict (id) do nothing;
alter table cs_push_config enable row level security; -- no policies: only the database itself reads it

create or replace function cs_push_dispatch() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare c cs_push_config%rowtype;
begin
  select * into c from cs_push_config where id = 'main';
  if c.url is null or c.secret is null then return new; end if;  -- push not set up yet: nothing to do
  begin
    perform net.http_post(
      url := c.url,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', c.secret),
      body := jsonb_build_object('notification_id', new.id));
  exception when others then
    raise warning 'push dispatch failed: %', sqlerrm;  -- a push problem must never block the real action
  end;
  return new;
end $$;
drop trigger if exists trg_push_dispatch on cs_notifications;
create trigger trg_push_dispatch after insert on cs_notifications for each row execute function cs_push_dispatch();

-- Who gets told about what ----------------------------------------------------------------------------
create or replace function cs_notify_new_message() returns trigger
language plpgsql security definer set search_path = public as $$
declare c cs_conversations%rowtype; v_to uuid; v_title text; v_first boolean;
begin
  select * into c from cs_conversations where id = new.conversation_id;
  if not found then return new; end if;
  v_to := case when new.sender_id = c.student_id then c.landlord_id else c.student_id end;
  select title into v_title from cs_properties where id = c.property_id;
  v_first := (select count(*) from cs_messages where conversation_id = new.conversation_id) = 1;
  insert into cs_notifications (user_id, kind, title, body, data)
  values (v_to, case when v_first then 'enquiry' else 'message' end,
          case when v_first then 'New enquiry' else 'New message' end,
          left(new.body, 100),
          jsonb_build_object('type', 'message', 'conversation_id', c.id, 'other_user_id', new.sender_id,
                             'title', coalesce(v_title, 'Conversation'), 'property_id', c.property_id));
  return new;
end $$;
drop trigger if exists trg_notify_new_message on cs_messages;
create trigger trg_notify_new_message after insert on cs_messages for each row execute function cs_notify_new_message();

create or replace function cs_notify_viewing() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_owner uuid; v_title text;
begin
  select owner_id, title into v_owner, v_title from cs_properties where id = new.property_id;
  if tg_op = 'INSERT' then
    insert into cs_notifications (user_id, kind, title, body, data)
    values (v_owner, 'viewing_request', 'New viewing request', 'A student asked to view "' || coalesce(v_title, 'your listing') || '".',
            jsonb_build_object('type', 'viewing_request', 'property_id', new.property_id));
  elsif new.status is distinct from old.status and new.status in ('confirmed', 'declined') then
    insert into cs_notifications (user_id, kind, title, body, data)
    values (new.student_id, 'viewing_update',
            case when new.status = 'confirmed' then 'Viewing confirmed' else 'Viewing declined' end,
            '"' || coalesce(v_title, 'The listing') || '"',
            jsonb_build_object('type', 'viewing_update', 'property_id', new.property_id));
  end if;
  return new;
end $$;
drop trigger if exists trg_notify_viewing on cs_viewing_requests;
create trigger trg_notify_viewing after insert or update on cs_viewing_requests for each row execute function cs_notify_viewing();

create or replace function cs_notify_listing_decision() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.moderation_status is distinct from old.moderation_status and new.moderation_status::text in ('approved', 'rejected', 'needs_changes') then
    insert into cs_notifications (user_id, kind, title, body, data)
    values (new.owner_id, 'listing',
            case new.moderation_status::text when 'approved' then 'Your listing is live' when 'needs_changes' then 'Your listing needs changes' else 'Your listing was not approved' end,
            coalesce(nullif(new.moderation_note, ''), '"' || new.title || '"'),
            jsonb_build_object('type', 'listing', 'property_id', new.id));
  end if;
  return new;
end $$;
drop trigger if exists trg_notify_listing_decision on cs_properties;
create trigger trg_notify_listing_decision after update of moderation_status on cs_properties for each row execute function cs_notify_listing_decision();

create or replace function cs_notify_review() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_owner uuid; v_title text;
begin
  select owner_id, title into v_owner, v_title from cs_properties where id = new.property_id;
  insert into cs_notifications (user_id, kind, title, body, data)
  values (v_owner, 'review', 'New review', new.rating || ' star' || case when new.rating = 1 then '' else 's' end || ' for "' || coalesce(v_title, 'your listing') || '"',
          jsonb_build_object('type', 'review', 'property_id', new.property_id, 'title', coalesce(v_title, 'Your listing')));
  return new;
end $$;
drop trigger if exists trg_notify_review on cs_reviews;
create trigger trg_notify_review after insert on cs_reviews for each row execute function cs_notify_review();

-- start_enquiry no longer makes its own notification: the message trigger above does, once.
create or replace function cs_start_enquiry(p_property_id uuid, p_body text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_owner uuid; v_conv uuid;
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  if not cs_is_active_user() then raise exception 'account suspended'; end if;
  if char_length(trim(p_body)) not between 1 and 2000 then raise exception 'invalid message'; end if;
  select owner_id into v_owner from cs_properties
   where id = p_property_id and moderation_status = 'approved' and availability_status = 'available'
     and (expires_at is null or expires_at > now());
  if v_owner is null then raise exception 'listing not available'; end if;
  if v_owner = auth.uid() then raise exception 'cannot enquire on your own listing'; end if;
  if exists (select 1 from cs_blocks where (blocker_id = v_owner and blocked_id = auth.uid())
                                         or (blocker_id = auth.uid() and blocked_id = v_owner)) then
    raise exception 'unavailable';
  end if;
  if (select count(*) from cs_messages where sender_id = auth.uid() and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'rate limit: too many messages';
  end if;
  insert into cs_conversations (property_id, student_id, landlord_id)
  values (p_property_id, auth.uid(), v_owner)
  on conflict (property_id, student_id) do update set property_id = excluded.property_id
  returning id into v_conv;
  insert into cs_messages (conversation_id, sender_id, body) values (v_conv, auth.uid(), trim(p_body));
  return v_conv;
end $$;

-- "Send me a test" in the app --------------------------------------------------------------------------
create or replace function cs_send_test_push() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'sign in required'; end if;
  if (select count(*) from cs_notifications where user_id = auth.uid() and kind = 'test' and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'rate limit: too many tests';
  end if;
  insert into cs_notifications (user_id, kind, title, body, data)
  values (auth.uid(), 'test', 'It works', 'Notifications are on for this phone.', jsonb_build_object('type', 'test'));
end $$;

revoke all on function cs_register_device, cs_unregister_device, cs_send_test_push from public, anon;
grant execute on function cs_register_device, cs_unregister_device, cs_send_test_push to authenticated;
