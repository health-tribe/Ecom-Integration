# Physical iPhone UAT Runbook — Run V2 & Final KliK Closure

- **Target Device:** `Admin’s iPhone` (`43922FE0-1D3C-56AE-921E-F9B285256AD8`, iPhone 15)
- **Installed Bundle:** `com.healthtribe.app` (`build/ios/iphoneos/Runner.app`, `217.3MB`, installed in-place preserving existing app data)
- **Backend Endpoint Compiled Into Build:** `http://192.168.1.16:8891` (`FLAVOR=dev`, PG17 `healthtribe_canonical_final_test`, `TEST_OTP=123456` for QA numbers)
- **Note:** All items below are **PENDING_PHYSICAL_UAT** until executed outdoors / on-device by the founder.

## Physical Test Checklist
1. **Run V2 Onboarding & Home (`RUN2 01`–`03`, `25`):**
   - Open Run from KliK floating dock → confirm mint `#F1FDEE` Run home (`JUST RUN`, real empty/week metrics, no hardcoded `12.4 km` or `+12 m`).
   - Tap `Running challenges · View ›` → confirm `Personal vs Challenge` clarifies Fitness sync vs UCGE challenge and official rewards remain disabled.
2. **Outdoor Run GPS, Background & Lock Screen (`RUN2 04`–`06`, `23`–`24`):**
   - Start a general Run without joining a challenge → grant Precise Location → lock screen and run/walk outdoors 3–5 minutes.
   - Verify **Run Live Activity** appears and updates on Lock Screen / Dynamic Island, Pause excludes paused duration from Moving Time, force-kill mid-run if testing `Interrupted session` recovery (`RUN2 24`), and resume cleanly.
3. **Post-Run Selfie, Recap & Explicit Share (`RUN2 07`–`19`):**
   - Finish run → verify `Capture the moment` optional selfie prompt → test front camera retake and Skip.
   - Save run (`RUN2 12`), open `Weekly insights` (`D/W/M/6M/Y`), tap run → `Run detail` → tap `Share run` → test `Stats only` vs `Protected route` (with Privacy Zone configured), choose `Buddies` or `Discover`, and verify failure/retry safety when Airplane Mode is toggled on.
4. **Symmetric Run / Trek Mutual Exclusion & Trek Authorization:**
   - Start a Run, attempt starting a Trek from KliK dock → confirm clean mutual-exclusion conflict (`HTTP 409` / clear block dialog); finish/abort Run, start Trek outdoors, attempt Run start → confirm symmetric conflict.
   - Share a Trek with and without a Story photo/network → confirm failed Stories post keeps Trek `PRIVATE`.
5. **Fitness Integration & KliK Overview Cleanup:**
   - Confirm KliK overview Fitness card no longer displays a redundant `Source:` chip.
   - Open Fitness combined screen → confirm both Run and Trek activities appear with detailed source attribution and Apple Health deduplication intact (no double-counting).
6. **Gulp Hydration, Native Widgets, Notifications, Buddy/Ping/Poke:**
   - Verify Gulp 4-card setup, native iOS Home Screen Widget quick water log & Run widget refresh, OS local hydration notification delivery + CTA deep link, and `Invite Buddy` / `@public_id` hidden-profile lookup enforcement across 2 accounts.
