-- Delete my account. Safe to run more than once.
-- The app first deletes the person's files (listing photos and ID documents) through the Storage API,
-- then calls cs_delete_my_account(), which removes the login and, by cascade, everything they own.

-- The person must be able to list and remove their own files.
drop policy if exists cs_vdocs_owner_delete on storage.objects;
create policy cs_vdocs_owner_delete on storage.objects for delete to authenticated
  using (bucket_id = 'cs-verification-docs' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists cs_photos_owner_list on storage.objects;
create policy cs_photos_owner_list on storage.objects for select to authenticated
  using (bucket_id = 'cs-property-photos' and (storage.foldername(name))[1] = auth.uid()::text);

create or replace function cs_delete_my_account() returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_role cs_user_role; v_suspended boolean;
begin
  if v_uid is null then raise exception 'sign in required'; end if;
  select role, is_suspended into v_role, v_suspended from cs_profiles where id = v_uid;
  if v_role = 'admin' then raise exception 'not allowed'; end if;          -- an admin must be demoted first
  if coalesce(v_suspended, false) then raise exception 'account suspended'; end if;  -- no escaping a suspension

  -- Moderation history stays, but no longer points at this person.
  update cs_audit_events set actor_id = null where actor_id = v_uid;
  update cs_verification_submissions set reviewed_by = null where reviewed_by = v_uid;
  update cs_reports set resolved_by = null where resolved_by = v_uid;

  -- Removes the login. Their profile, listings, photos records, messages, saved items, reviews,
  -- viewing requests and ID document records all follow by cascade.
  delete from auth.users where id = v_uid;
end $$;

revoke all on function cs_delete_my_account from public, anon;
grant execute on function cs_delete_my_account to authenticated;
