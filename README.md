# CampusStay (Stage 1)

Flutter + Supabase student-accommodation marketplace for Nigeria.
**Status: Stage 1 foundation. Nothing here has been compiled or run yet.** See "Status" below.

## Setup from Termux / GitHub
1. Create a new GitHub repo and extract this ZIP into it, then commit and push to `main`.
2. In Supabase, create a project. In the SQL editor run, in order:
   `supabase/migrations/0001_schema.sql`, `0002_storage.sql`, `supabase/seed.sql`.
3. In the GitHub repo: Settings > Secrets and variables > Actions, add
   `SUPABASE_URL` and `SUPABASE_ANON_KEY` (the anon/publishable key only).
4. Run the "Build Android APK" workflow. Download the `campusstay-apk` artifact.
5. To make an admin: sign up normally, then in the SQL editor run
   `update cs_profiles set role = 'admin' where id = '<your user id>';` (the app can never grant admin).

Android platform files are generated in CI by `flutter create`, so they are not in the repo.
Without the two secrets the app builds in **development mode** with fictional sample listings.

## Environment variables (no values committed)
| Name | Where | Purpose |
|---|---|---|
| SUPABASE_URL | GitHub secret / --dart-define | Project URL |
| SUPABASE_ANON_KEY | GitHub secret / --dart-define | Anon (publishable) key |
Never put the service-role key or database password in the app or repo.

## Status
Implemented in Stage 2 (written, unverified): landlord dashboard with stats and renewal reminders, 5-step add/edit property flow (details, photos, facilities, verification upload, review), listing management (pause, resume, mark rented, renew, delete), viewing requests, view counting, migration 0003 (fixes + landlord stats).

Stage 3 (written, unverified): admin console (review queue, approve/reject/request changes, reports with remove/suspend/dismiss,
verification document review with short-lived signed links, landlord leads, audit log), block and report a person from a chat,
typed error handling with specific friendly messages and timeouts everywhere, public landlord submission web page.

Property features update: schools (272 institutions in all 36 states and the FCT, with a searchable picker and "my school isn't listed"), a 7-step add-property flow with bedrooms, bathrooms, kitchen, furnishing, who it suits, availability, costs and instalments, house rules and 30 grouped facilities, and student filters for school, bedrooms, furnishing, gender and facilities. Run `0006_property_features.sql` then `0007_schools_nigeria.sql`. The school list was written from general knowledge, so spot-check it; fix or add schools with SQL on `cs_universities`.

Map and contact update: landlords pin the property on a map (step 2 of Add Property). Students see an approximate ~500 m area; the exact pin and address are released by the database only to the owner, admins, and a student whose viewing the landlord has confirmed. A map view shows listings as price pins. Landlords choose who can see their phone (hidden, after a student messages them, or everyone signed in); the server decides, the number is fetched only when a student taps Call or WhatsApp, and each reveal is rate limited and logged. Run `0008_location_contact.sql`. Maps use OpenStreetMap's public tiles by default, which suit testing only; before real traffic, set the optional `MAP_TILE_URL` and `MAP_ATTRIBUTION` secrets to a tile provider you have an account with.

Plain-language update: the add-property flow asks how long it takes to walk to school (instead of kilometres), typical okada, keke and bus fares to the school gate with one-tap amounts, how light and water are paid, and offers a suggested title and description. Property types are big cards, there is a Help button, and text is larger on that screen. Students see "Getting to school", bills, and can filter by walking time. Run `0009_transport_bills.sql`.

Tools update: landlords can copy a listing, track spaces left (it marks the listing rented at zero), see views, saves, enquiries and viewings per listing, and show students how fast they usually reply. Students can share a listing (WhatsApp or copy; never the exact address or phone), compare up to 3 saved places side by side, save searches and see how many new matches appeared, and get scam warnings in chat plus a safety checklist on every listing. Run `0010_landlord_student_tools.sql`. Optional secret `APP_LINK` adds your app link to shared listings.

Quality update (10 items): forgot password inside the app with a code (edit the Supabase "Reset Password" email template so it contains `{{ .Token }}`, for example "Your CampusStay code is {{ .Token }}"); in-app Terms of use and Privacy policy with an "I agree" box that is recorded; reviews and ratings from students whose viewing was confirmed and has happened, shown without names, with landlord replies and reporting; choose the cover photo; saved listings and the first page of listings still open with no signal and are cleared on log out; voice typing for text boxes; one-tap quick replies in chat; admin schools manager, bulk approve or reject, and an analytics page. Run `0011_reviews_terms_analytics.sql`. The terms and privacy texts describe what the app does today but are not legal advice: have a lawyer review them before launch.

Signing: run `bash tool/make_keystore.sh` once in Termux, from the repo folder. It creates your upload key, stores it in GitHub secrets (`KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_PASSWORD`, `KEY_ALIAS`), and saves a copy in `~/campusstay-keys`. Back that folder up somewhere safe: GitHub can use the key but can never give it back. Every build then signs the APK and an app bundle (`.aab`, which is what the Play Store takes) with it, numbers each build automatically, and fails if a release key is set but the debug key was used. With no key set, builds still work but are debug-signed and a warning is shown. When you publish, turn on Play App Signing so Google holds the real signing key and yours is only an upload key that can be reset if lost. The app id is `com.campusstay.campusstay` and cannot be changed after publishing.

App control: before anyone gets in, the app asks Supabase (`cs_app_status`) whether this build must update, may update, or whether there is an announcement or emergency pause. Settings live in one row of `cs_app_config`, editable in the admin app (App updates and messages) or in the Supabase SQL editor. Builds are numbered by the GitHub run number, passed to the app as BUILD_NUMBER. If Supabase cannot be reached, people are let in unless the phone already knows its build is below the minimum. Run `0012_app_control.sql`.

Publishing a release: `gh workflow run "Build Android APK" -f publish=true -f notes="What's new"` builds, signs and publishes a GitHub Release (tag `build-N`) with `campusstay-arm64.apk`, `campusstay-arm32.apk` and `SHA256SUMS.txt`. Ordinary pushes publish nothing, and a debug-signed build is never published. The stable update link is `https://github.com/zetrasystemsq8-beep/campusstay/releases/latest/download/campusstay-{abi}.apk` ({abi} is filled in per phone). Public repositories only: a private repo's release files need a login.

Delete account: Privacy & Security, then Delete my account (type DELETE). The app first removes the person's listing photos and ID documents from storage, then calls `cs_delete_my_account()`, which removes the login and, by cascade, everything they own. Admins and suspended accounts cannot use it. The login system is shared with other apps in the same Supabase project, so a deleted account loses its login in all of them. Run `0013_delete_account.sql`. A pre-launch clean-up script that clears all listings and test data while keeping accounts is in `supabase/tools/wipe_campusstay_data.sql` (never run automatically).

Push notifications: Firebase Cloud Messaging. Database triggers write a row in `cs_notifications` for new messages, viewing requests and decisions, reviews and listing decisions; a trigger on that table calls the `cs-send-push` edge function (address and secret in `cs_push_config`), which sends it to each phone in `cs_device_tokens`. Setup: create a Firebase project and Android app `com.campusstay.campusstay`; store its `google-services.json` as the GitHub secret `GOOGLE_SERVICES_JSON` (base64); put the Firebase service account JSON in the Supabase function secret `FCM_SERVICE_ACCOUNT` and a long random `PUSH_WEBHOOK_SECRET`; deploy `cs-send-push` with JWT verification off; then set `cs_push_config.url` and `.secret`. Run `0014_push_notifications.sql`. Profile > Notifications has a "Send me a test" button.

CS accounts: every CampusStay profile has a visible code (CS-001234) and a CampusStay profile is made only for sign-ups that come from this app (or for a login from another app the first time it opens CampusStay). `supabase/tools/list_campusstay_accounts.sql` shows who is who; `clear_campusstay_accounts.sql` clears them safely (it keeps admins and listed emails, and by default keeps the logins so other apps are untouched); `emergency_kit.sql` holds paste-ready blocks to pause the app, show a message, force or schedule an update. Run `0015_cs_accounts.sql`.

Alert pop-ups: notifications use a loud channel (`cs_alerts`, created by the app and named in the Android manifest by CI) so they pop up like a chat app, and a real phone notification is shown even while the app is open. The notification library needs Java desugaring, which CI turns on with `tool/patch_android_desugar.py`.

All CampusStay database objects, buckets and functions are prefixed `cs_` / `cs-` so they can share a Supabase project with other apps. Run `supabase/all_in_one.sql` once (or the four migrations in order).

## Public landlord page
1. Deploy the edge function (paste `supabase/functions/cs-submit-listing/index.ts` into Supabase > Edge Functions, name it `cs-submit-listing`, turn OFF "Verify JWT"; or `supabase functions deploy cs-submit-listing --no-verify-jwt`).
   Optionally set a secret `IP_HASH_SALT` (any random text).
2. In the GitHub repo: Settings > Pages > Source: GitHub Actions. Push; the `Deploy landlord page` workflow publishes `web/landlord-submit` using your two existing secrets.
3. Share the Pages link on WhatsApp. Submissions arrive in the admin app under Leads. Nothing is ever published automatically.

## Errors and timeouts
All network calls go through `Net.run` (15 s, 60 s for uploads). Failures become typed errors (offline, timeout, invalid login, duplicate, forbidden, rate limited, blocked, file too large and more), each with its own wording. Unclassified errors are never hidden: they show a support reference, can be copied with details, and are logged with a stack trace.

Run the three older migrations in order too (0001, 0002).

Implemented in Stage 1 (written, unverified): splash, role choice, sign up/in/reset, student home, explore with filters and pagination,
saved listings, property detail with gallery, message landlord, request viewing, report listing, messages thread, profile/logout,
design tokens and reusable widgets, full schema with RLS, triggers, storage policies, admin RPCs with audit log, unit tests, CI.

Not implemented: scheduled expiry reminders (reminders show in-app only), push notifications, converting a lead into a listing automatically (admins call the landlord and help them sign up), account deletion, ads, push notifications, blocking UI,
university picker, real photography (listings without photos show an honest "No photo uploaded" state).

## Must be verified manually
- `flutter analyze` / `flutter test` / APK build in CI (not run yet).
- Every RLS policy against a live Supabase project, using two student accounts, a landlord and an admin.
- Signup role assignment, `start_enquiry` rate limit, storage policies, email confirmation flow.
- Appearance against the reference on a real device.
