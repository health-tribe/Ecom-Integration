# NATIVE DEVICE UAT RUNBOOK — ADMIN'S IPHONE

**Target Device:** `Admin’s iPhone` (`43922FE0-1D3C-56AE-921E-F9B285256AD8`)  
**Installed Build:** `com.healthtribe.app` (`fd84ceb`, `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8891`), in-place install preserving existing device data (`databaseSequenceNumber: 9828`)  
**Local Backend Runtime:** FastAPI `0.0.0.0:8891` (`http://192.168.1.16:8891`) backed by PG17 `healthtribe_canonical_final_test`  
**Local Admin Console:** `http://127.0.0.1:4176/` -> `http://127.0.0.1:8891`  
**Status Classification:** `PENDING_FOUNDER_UAT` / `PENDING_NATIVE_VERIFICATION` (device build installed; founder physical interaction required)

---

## Pre-Flight Check

1. Ensure iPhone and Mac are on the same LAN (`192.168.1.x`; Mac IP `192.168.1.16`).
2. Confirm `/health` responds on `http://192.168.1.16:8891`.
3. Local OTP dev login: enter test phone number + OTP `123456` (`ENABLE_TEST_LOGIN=true`, `TEST_PHONE_NUMBERS="*"`).

## Part I — Gulp Hydration Physical UAT Checklist

1. **Entry Point & Animated Curtain:**
   - Open KliK circular floating navigation -> tap **Gulp**.
   - Confirm Meet Gulp animated water-drop curtain slides up once with live policy values from `/api/hydration/state` (not hardcoded rewards; disabled `alerts` card hidden/marked disabled as configured).
   - Dismiss/continue via CTA and confirm curtain does not re-trigger unexpectedly on rebuild/tab switch.
2. **Authoritative Personal Goal (`Orange Card`):**
   - Set a custom personal hydration target via interactive bottle selector and save.
   - Force close & relaunch app -> confirm goal persists across sessions.
   - *(Admin Test)* Set clinician cap via Admin Gulp panel -> refresh app -> verify goal slider locks (`clinicianLimitAuthoritative = true`) and cannot be raised/disabled from client.
3. **Consolidated Reminders (`Green Card`):**
   - Select interval (e.g., `60 minutes`) & custom window (`08:00` – `20:00`) -> confirm estimated count updates dynamically -> Save.
   - Verify local notification permission prompt if not granted; confirm scheduled local test reminder fires with dynamic template & taps through deep link (`healthtribe://gulp`) without opening KliK camera.
   - Turn reminders `Off` -> verify pending local notifications cancel.
4. **Water Logging & Fitness Reflection:**
   - Log quick glass & custom quantities -> verify today's intake, remaining target, and timestamped history update.
   - Open Fitness / Activity hydration summary -> verify identical canonical millilitres and source attribution (`manual`).
   - If Apple Health water records exist -> verify synced Health rows appear read-only and are never editable/double-counted.
5. **Native Home-Screen Widget (`Blue Card`):**
   - Add the actual native Gulp home-screen widget (`HealthTribeHydrationWidget`) on iOS Home Screen.
   - Log water using widget quick-log action / widget tap -> reopen app -> verify Flutter & widget App Group snapshot stay in sync.
   - Check Widget Setup card -> confirm native evidence binds `device_id` (`healthtribehydrationwidget`) or reports honest `PENDING_VERIFICATION` if unavailable.
6. **48-Hour Qualification Verification (Isolated Test Clock / No Phone Clock Change):**
   - Leave device OS clock untouched! Use backend Admin/QA isolated test clock ONLY in test environment to inspect qualification countdown UI.
   - Verify `rewards_payout_enabled = false` in `v1` blocks live Silver/Gold wallet credit while UI clearly distinguishes `ACTIVE` / `PENDING_VERIFICATION` vs `CREDITED`.
7. **Logout & Account Switching:**
   - Log out -> verify all Gulp local notifications (`650000..650999`) cancel, widget App Group snapshot resets, and switching accounts never leaks prior hydration totals or `device_id` reward evidence.

---

## Part II — Physical Social Discovery, Invite Link & Buddy / Ping / Trek / Poke Checklist

1. **Authoritative Public User ID (`@public_id`):**
   - Open Profile -> verify `@public_id` pill renders -> tap **Copy** and paste into Search on a second QA device/account.
   - Verify public profile displays `@public_id`, `Follow`, and independent Buddy status (`Add Buddy`) without exposing mobile number, email, or weight.
2. **Search & Follow != Buddy Isolation:**
   - In **Buddies**, search by `@public_id` and by display name (`>= 2` chars).
   - Tap `Follow` on Account B -> confirm Buddy CTA stays `Add Buddy` and Poke/Ping remain unavailable until Buddy acceptance.
3. **"Invite a Buddy" Share Sheet (WhatsApp, Messages, Instagram, Share/Copy Link):**
   - From Profile, Buddies, MyBuddy, or Trek Detail, tap **Invite Buddy**.
   - Verify rounded mint sheet opens matching design, **Copy link** copies `"Join me on Health Tribe!... https://healthtribe.co.in/invite/buddy/..."`, and native **Share link** opens iOS share sheet.
   - Tap **WhatsApp**, **Messages**, and **Instagram** -> verify WhatsApp/Messages launch with prefilled text (or honest OS share sheet fallback when an app is absent); confirm dead `"Send in chat"` button does not appear.
4. **Universal Link, Code Fallback & Pending Request Lifecycle:**
   - Test opening `healthtribe://invite/buddy/<token>` (and `https://healthtribe.co.in/invite/buddy/<token>` after DNS/AASA hosting) on Account B (installed app) -> verify preview screen shows inviter profile and explicit **Send Buddy Request** button (never auto-accepts).
   - Test **Redeem Code** fallback inside Buddies screen cleanly recovers a copied URL or opaque token even after fresh login.
   - Accept on Account A -> verify both accounts can now send **Ping** / **Trek invitation**; verify **Poke** stays restricted until both toggle mutual habit-sharing consent.
5. **Logout & Account-Switch Token Isolation:**
   - Open an invite while logged out -> switch accounts or sign out cleanly -> confirm `clearForAccountTeardown()` prevents unintended cross-account redemption.
