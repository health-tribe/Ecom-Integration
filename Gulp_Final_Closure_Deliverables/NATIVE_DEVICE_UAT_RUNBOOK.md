# NATIVE DEVICE UAT RUNBOOK — ADMIN'S IPHONE

**Target Device:** `Admin’s iPhone` (`43922FE0-1D3C-56AE-921E-F9B285256AD8`, iPhone 15 `iPhone15,4`)  
**Installed Build:** `com.healthtribe.app` (`6435a47`, `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8891`), in-place install preserving existing device data (`databaseSequenceNumber: 9820`)  
**Local Backend Runtime:** FastAPI `0.0.0.0:8891` (`http://192.168.1.16:8891`) backed by PG17 `healthtribe_canonical_final_test`  
**Local Admin Console:** `http://127.0.0.1:4176/` -> `http://127.0.0.1:8891`  
**Status Classification:** `PENDING_FOUNDER_UAT` / `PENDING_NATIVE_VERIFICATION` (device build installed; founder physical interaction required)

---

## Pre-Flight Check

1. Ensure iPhone and Mac are on the same LAN (`192.168.1.x`; Mac IP `192.168.1.16`).
2. Confirm `/health` responds on `http://192.168.1.16:8891`.
3. Local OTP dev login: enter test phone number + OTP `123456` (`ENABLE_TEST_LOGIN=true`, `TEST_PHONE_NUMBERS="*"`).

## Physical UAT Checklist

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
