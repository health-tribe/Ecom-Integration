# NATIVE DEVICE UAT RUNBOOK — GULP HYDRATION (FOUNDER IPHONE)

> **Status:** **`PENDING_FOUNDER_UAT` / `PENDING_NATIVE_VERIFICATION`** — Build `com.healthtribe.app` (`fb24e34`, `216.6 MB`, `databaseSequenceNumber: 9812`) is installed on **`Admin’s iPhone`** (`43922FE0-1D3C-56AE-921E-F9B285256AD8`), pointing to live canonical FastAPI at **`http://192.168.1.16:8891`**. Do not mark physical items passed until executed directly on device.

## Pre-Flight Check
- Ensure Mac and `Admin’s iPhone` are on the same local Wi-Fi (`192.168.1.x`).
- Confirm local canonical backend is reachable: open Safari on iPhone -> `http://192.168.1.16:8891/openapi.json`.
- If signing in fresh (`ENABLE_TEST_LOGIN=true`), use any 10-digit Indian mobile number with test OTP **`123456`** (do **not** alter the phone system clock; use an isolated Admin/server test clock window if simulating 48h expiry).

## Gulp Hydration Founder Walkthrough Checklist

- [ ] **1. Entry Points & Curtain (`GS0`):** Open KliK circular navigation -> tap **Gulp** -> confirm animated 5-layer Gulp droplet mascot & bottom-sheet curtain render smoothly; tap `Set Hydration` -> confirm curtain does not re-open automatically on app rebuild/re-entry.
- [ ] **2. Personal Hydration Goal (`GS2`):** Select a bottle preset or custom ml amount (verify existing goal loads if set, and toggling clinician restriction caps maximum input properly) -> Save -> confirm Orange Daily Goal card becomes `ACTIVE`.
- [ ] **3. Reminder Dial & Window (`GS3`):** Select `30` / `60` / `90` / `120` min on circular dial, test preset (`8 AM - 9 PM`) & custom start/end time, confirm estimated nudges count updates dynamically -> Save -> confirm Green Reminders card becomes `ACTIVE`.
- [ ] **4. Log Water & Fitness / Health Sync (`A8`):** Log quick `250 mL` & custom volume -> pull down Fitness / Health Vital Hydration cards and verify identical daily total, manual attribution, undo/edit, and 7-day/30-day chart trends.
- [ ] **5. Apple HealthKit Read-Only Check:** Grant Apple Health water read permission (if testing Health water samples), tap Sync Health in Gulp Tracker, verify imported Health entries are visibly marked read-only and cannot be edited/deleted manually, and are never double-counted with manual logs.
- [ ] **6. Native iOS Home Screen Widget (`GS4`/`GS7`):** Before adding widget, tap Verify -> confirm honest pending/not-detected message (`PENDING_VERIFICATION` / `NOT_DETECTED`, not falsely `EARNED`). Add iOS **Hydration** widget from iOS Home Screen Gallery -> log water (`+250 mL` or `Open Gulp` CTA) -> confirm synchronization inside Gulp app & retry widget verification.
- [ ] **7. Alerts & OS Notification Delivery (`GS5`/`GS8`):** Open Yellow Alerts card -> check permission state, authorize notifications, send Test Notification from Alerts screen, tap notification CTA (`Log water`) and confirm it routes directly into Gulp (note: `alerts` reward task stays `CAMPAIGN_DISABLED` in `v1` pending compliance approval).
- [ ] **8. Disable, Restart & Account Switch Teardown:** Turn Reminders & Alerts Off -> confirm scheduled reminders cancel cleanly -> kill & relaunch app -> confirm persistence -> test logout / switch accounts and confirm zero stale hydration numbers remain in app or Home Screen widget.
- [ ] **9. Simulated 48h Qualification & Test Wallet Check:** *(In QA using isolated server/Admin policy clock, never device clock)* — Verify simulated completion honors `rewards_payout_enabled = false` until Admin enables payout, and once enabled in test credits integer Silver cleanly (`2000` Silver = `2` Gold = `INR 2`).
- [ ] **10. Preservation Regression Spot-Check:** Confirm KliK meal camera/YAP voice, meal plan + grocery PDF export, General GPS Run (`official running rewards disabled`), and non-active Figma `Trek`/`Ping`/`Poke`/`Buddy` placeholders remain unaffected.
