-- LOOK BEFORE YOU CLEAR: lists every CampusStay profile with its CS code, email and how sure we are
-- that it really is a CampusStay account. Changes nothing.
--   confirmed  = signed up through CampusStay (accepted its terms), or is a landlord/agent/admin, or has CampusStay activity
--   unconfirmed = a plain student profile with no CampusStay activity. It may belong to your other app's user,
--                 because older versions made a CampusStay profile for every sign-up.
select
  p.account_code as cs_code,
  u.email,
  p.role,
  case when p.terms_version is not null or p.role <> 'student'
         or exists (select 1 from cs_properties x where x.owner_id = p.id)
         or exists (select 1 from cs_conversations x where x.student_id = p.id or x.landlord_id = p.id)
         or exists (select 1 from cs_favourites x where x.user_id = p.id)
         or exists (select 1 from cs_viewing_requests x where x.student_id = p.id)
         or exists (select 1 from cs_saved_searches x where x.user_id = p.id)
         or exists (select 1 from cs_device_tokens x where x.user_id = p.id)
       then 'confirmed' else 'unconfirmed' end as how_sure,
  p.created_at::date as joined
from cs_profiles p
join auth.users u on u.id = p.id
order by p.account_code;
