-- ============================================================================================
-- EMERGENCY KIT. Run any ONE block in the Supabase SQL editor. Phones pick it up the next time the app
-- opens (or comes back after 15 minutes). No new build needed.
-- ============================================================================================

-- 1) PAUSE THE WHOLE APP with a message (nobody gets in)
update cs_app_config set
  message_title = 'CampusStay is paused',
  message_body = 'We are fixing a problem. Please try again in a little while.',
  message_level = 'critical', message_blocking = true, message_until = null
where id = 'main';

-- 2) SHOW A MESSAGE but let people keep using the app
update cs_app_config set
  message_title = 'Please read',
  message_body = 'PUT YOUR MESSAGE HERE',
  message_level = 'warning', message_blocking = false, message_until = now() + interval '3 days'
where id = 'main';

-- 3) CLEAR ANY MESSAGE (also brings the app back after a pause)
update cs_app_config set message_title = null, message_body = null, message_blocking = false, message_until = null
where id = 'main';

-- 4) FORCE EVERYONE TO UPDATE (replace 40 with the newest build number, and put your link in)
update cs_app_config set min_build = 40, latest_build = 40,
  update_url = 'https://github.com/zetrasystemsq8-beep/campusstay/releases/latest/download/campusstay-{abi}.apk',
  update_notes = 'Important fixes.'
where id = 'main';

-- 5) ASK PEOPLE TO UPDATE, with a deadline (the "grace date"). After that date the old version stops working.
update cs_app_config set latest_build = 40, min_build = 0,
  grace_until = (current_date + 14)::timestamptz + interval '23 hours 59 minutes',
  update_url = 'https://github.com/zetrasystemsq8-beep/campusstay/releases/latest/download/campusstay-{abi}.apk',
  update_notes = 'New version with fixes and new features.'
where id = 'main';

-- 6) TAKE BACK A FORCED UPDATE (if you set it by mistake)
update cs_app_config set min_build = 0, grace_until = null where id = 'main';

-- LOOK AT WHAT IS SET NOW
select min_build, latest_build, grace_until, update_url, message_title, message_body, message_blocking, message_until from cs_app_config;
