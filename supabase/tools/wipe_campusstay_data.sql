-- ============================================================================================
-- CAMPUSSTAY DATA WIPE  (pre-launch clean-up)
-- Removes every listing and everything attached to it, all messages, reviews, reports, saved
-- items, viewing requests, notifications, leads and the audit log.
-- KEEPS: all user accounts (including yours and your admin), the school list, the facilities
--        list, and your app update settings.
-- It does NOT touch your other app. It cannot be undone, so run it once and only when sure.
-- After it, also empty the two storage buckets (steps are in the notes at the bottom).
-- ============================================================================================
begin;

delete from cs_reviews;
delete from cs_contact_reveals;
delete from cs_saved_searches;
delete from cs_notifications;
delete from cs_reports;
delete from cs_blocks;
delete from cs_messages;
delete from cs_conversations;
delete from cs_viewing_requests;
delete from cs_favourites;
delete from cs_verification_submissions;
delete from cs_property_locations;
delete from cs_property_amenities;
delete from cs_property_photos;
delete from cs_properties;
delete from cs_landlord_submissions;   -- leads from the web form (remove this line to keep real leads)
delete from cs_audit_events;           -- the admin action log (remove this line to keep it)

commit;

-- Check: every number below should be 0.
select 'listings' as what, count(*) from cs_properties
union all select 'photos', count(*) from cs_property_photos
union all select 'messages', count(*) from cs_messages
union all select 'conversations', count(*) from cs_conversations
union all select 'viewing requests', count(*) from cs_viewing_requests
union all select 'reviews', count(*) from cs_reviews
union all select 'reports', count(*) from cs_reports
union all select 'saved items', count(*) from cs_favourites
union all select 'ID documents', count(*) from cs_verification_submissions
union all select 'leads', count(*) from cs_landlord_submissions;

-- ============================================================================================
-- OPTIONAL, SEPARATE STEP: delete specific TEST ACCOUNTS.
-- Your login system is shared with your other app, so a deleted account loses its login in BOTH apps.
-- Never delete by role or "all"; delete only emails you recognise. First look at who exists:
--
--   select u.email, p.role, u.created_at
--   from auth.users u join cs_profiles p on p.id = u.id
--   order by u.created_at desc;
--
-- Then, with your own list (remove the two leading dashes on the line), run this:
--
--   delete from auth.users where email in ('test-landlord@example.com', 'test-student@example.com');
--
-- Do not delete your admin account.
-- ============================================================================================

-- STORAGE FILES (photos and ID documents):
-- SQL cannot safely delete the actual files, so do this once in the Supabase dashboard:
--   Storage -> cs-property-photos -> open the bucket -> select all -> Delete
--   Storage -> cs-verification-docs -> open the bucket -> select all -> Delete
-- (Each bucket has a three-dot menu with "Empty bucket" as an alternative.)
