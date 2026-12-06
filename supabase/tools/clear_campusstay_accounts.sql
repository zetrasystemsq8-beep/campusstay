-- ============================================================================================
-- CLEAR ALL CAMPUSSTAY ACCOUNTS
-- Removes every CampusStay profile and everything attached to it: listings, photos records, messages,
-- reviews, saved items, viewing requests, device addresses and ID document records.
-- KEEPS: admin accounts, and any email you list in keep_emails below.
--
-- Two modes (change the switch below):
--   delete_logins = false  (SAFE, default)  Removes CampusStay data only. People keep their login, so your
--                          other app is not touched. They get a fresh CampusStay profile if they open the app again.
--   delete_logins = true   ALSO deletes the login of accounts that were created through CampusStay. Those people
--                          can no longer sign in to ANY app that shares this login system.
--
-- Run tool: list_campusstay_accounts.sql first and look at who is in the list.
-- It cannot be undone. Afterwards empty the two storage buckets (steps at the bottom).
-- ============================================================================================
do $$
declare
  delete_logins boolean := false;                           -- change to true only if you are sure
  keep_emails text[] := array['PUT-YOUR-EMAIL-HERE@example.com'];  -- accounts to keep, besides admins
  n_profiles int := 0;
  n_logins int := 0;
begin
  create temp table _cs_clear on commit drop as
    select p.id, (p.terms_version is not null) as created_here
    from cs_profiles p
    join auth.users u on u.id = p.id
    where p.role <> 'admin' and not (lower(u.email) = any (select lower(e) from unnest(keep_emails) e));

  select count(*) into n_profiles from _cs_clear;

  -- Moderation history stays, but stops pointing at people who are going.
  update cs_audit_events set actor_id = null where actor_id in (select id from _cs_clear);
  update cs_verification_submissions set reviewed_by = null where reviewed_by in (select id from _cs_clear);
  update cs_reports set resolved_by = null where resolved_by in (select id from _cs_clear);

  delete from cs_profiles where id in (select id from _cs_clear);   -- everything they own follows by cascade

  if delete_logins then
    delete from auth.users where id in (select id from _cs_clear where created_here);
    get diagnostics n_logins = row_count;
  end if;

  raise notice 'Cleared % CampusStay accounts. Logins deleted: %', n_profiles, n_logins;
end $$;

-- Check: who is left?
select p.account_code, u.email, p.role from cs_profiles p join auth.users u on u.id = p.id order by p.account_code;

-- STORAGE FILES: empty the two buckets once in the dashboard.
--   Storage -> cs-property-photos -> select all -> Delete
--   Storage -> cs-verification-docs -> select all -> Delete
