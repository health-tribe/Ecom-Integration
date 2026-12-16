# Running Challenge — Step 3A UI/UX & Figma Gap Executive Report

**Date:** 2026-12-15  
**Repository:** `C:\Project\HealthTribe\Health-Tribe-App` (`aws-production-migration` @ `9aeb192139366793f27b0522c55996dbfd46330c`)  
**Flutter / Dart:** `3.47.6` (stable) / `3.13.5`  
**Connected Android Device:** `24116RNC1I` (`8db987af`, Android 16, `720×1640`) — Discover card verified via live device screenshot (`com.healthtribe.app/.MainActivity`); remaining interactive screens `NOT_VERIFIED_ON_DEVICE (founder interaction required)`.

---

## 1. Current Running Challenge UI Architecture
- **Screens & Widgets:** `RunChallengePage` (`1,927` lines, housing overview, `_ReadyPage`, `_RunPermissionPage`, `_PrivacyPage`, `_RunPlacePicker`, `_RunPhotoReview`, `_RunSharePage`, `_RunFeed`), `RunTrackingPage` (`410` lines, isolated `ValueListenableBuilder` + `ListenableBuilder` live tracking), `RunRoutePreview` / `LiveRunMap` / `RunRoutePainter` / `RunRouteCache` (`398` lines), `RunChallengeUi` (`154` lines), `LocalChallengeHero` (`challenge_shared_widgets.dart`), and `ChallengeHubPage._isRunningChallenge` (`challenge_hub_page.dart` for official running templates).
- **State & Services (Protected):** `RunTracker` (`ChangeNotifier`), `RunChallengeStore` (`Hive` + `SharedPreferences`), `RunningRepository` / `RunningQueue`, `RunningSyncCoordinator` (`runningSyncCoordinatorProvider`), `RunYourWayWidget`.

## 2. Inventory Coverage Summary (From `56_running_ui_screen_inventory.csv`, 50 Targets)
- **`IMPLEMENTED` (including `1` `IMPLEMENTED (code) / NOT_VERIFIED (device)`):** `29` targets (`RS-01`, `02`, `05`–`10`, `13`–`15`, `17`, `19`, `21`–`26`, `32`, `33`, `36`, `37`, `44`–`49`)
- **`PARTIAL`:** `12` targets (`RS-11`, `18`, `20`, `27`–`29`, `34`, `35`, `38`, `40`, `41`, `50`)
- **`EMBEDDED_IN_EXISTING`:** `2` targets (`RS-03` Enrollment, `RS-16` Pause screen)
- **`MISSING`:** `7` targets (`RS-04` Join confirmation, `RS-12` Pre-run countdown, `RS-30` Validation pending, `RS-31` Activity rejected, `RS-39` Streak progress, `RS-42` Reward confirmation, `RS-43` Leaderboard)

## 3–14. Key Audit Findings (Condensed Executive Summary)
- **3. Missing Screens:** Pre-run countdown (`RS-12`), Join confirmation (`RS-04`), Validation pending (`RS-30`), Activity rejected explanation (`RS-31`), Streak progress (`RS-39`), Reward confirmation (`RS-42`), Leaderboard (`RS-43`).
- **4. Partially Implemented Screens:** Instructions/first-run onboarding (`RS-11`), Finish confirmation (`RS-18`), Accidental touch lock (`RS-20`), Sync pending/failed/success UI (`RS-27`–`29`), Running History (`RS-34`), Activity Detail (`RS-35`), Daily Achievement (`RS-38`), Challenge Completion (`RS-40`), Reward Eligibility (`RS-41`), Running Settings (`RS-50`).
- **5. Reusable Components:** `RunPage`, `RunPanel`, `RunButton`, `RunHeading`, `RunMetric`, `RunRoutePreview`, `LiveRunMap`, `RunRoutePainter`, `RunRouteCache`, `LocalChallengeHero`, `RunTracker`, `RunChallengeStore`, `RunningQueue`, `RunningSyncCoordinator`.
- **6. Figma References:** 15 downloaded reference PNGs (`11808:2533`..`12015:3509`) + 2 integrated canonical SVGs (`mascot_run_kettlebell__12284_25518.svg`, `mascot_run_monster__12284_25476.svg`).
- **7. Confirmed Figma-to-Flutter Gaps:** Overview missing `20 Joined`, `CHALLENGE STATUS` 10-segment card, and timeline photo thumbnails (`11808:2533`); `_ReadyPage` missing route/zone preview (`11808:2537`); `_RunPermissionPage` missing precision diagram (`11808:2541`); `RunTrackingPage` differs in hero `ELAPSED TIME` hierarchy & `End run` label (`11808:2545`); Discover card shows `1 m` dev goal (`device_current.png`).
- **8. Navigation Issues:** 1-tap `Finish run` without confirmation when `>= runMinimumSaveMeters`; silent `PopScope` back block; no unified History or Settings entry point.
- **9. Visual Consistency Issues:** Running uses `#12D86D` / `#EDFCEF` (matching Figma Running) vs global `AppColors` (`#2D6A4F` / `#F8F9FA`); lacks semantic amber/red warning tokens; no dark mode; floating bottom nav overlaps bottom card on `720×1640` Discover (`device_current.png`).
- **10. Live Tracking Usability Issues:** Raw `GPS accuracy` shown prominently; `LiveRunMap` strip (`0.38` width) is narrow on `720×1640`; `Avg. stride` displays unavailable (`—`) until session step/cadence sensor is wired.
- **11. Completion Screen Issues:** Does not yet separate `Saved locally` vs `Sync pending/failed/synced` vs `Server validation` vs `Challenge credit` chips.
- **12. Running History Issues:** Only day-filtered `_RunFeed` exists; no unified `Today`/`Week`/`Month` history list, charts, or activity detail page.
- **13. Responsive Design Issues:** `720×1640` Discover bottom-nav overlap; tight `0.62/0.38` top panel wrapping at large system font scales; iOS SafeArea/notch unverified on physical device.
- **14. Offline & Error State Issues:** `RunningSyncCoordinator` states (`pendingSync`, `syncFailed`, `rejected`) are not surfaced in UI; weak/lost GPS uses green `runMapColor` instead of amber/red.

## 15–20. Protection, Independence, Priorities & Next Phase
- **15. Protected Functionality:** `RunTracker` GPS sampling/filtering/distance, `RunChallengeStore` persistence, `RunningQueue`/`RunningSyncCoordinator`, `walletAccountProvider` isolation, `RunPrivacyZone` trimming, `RunRouteCache` optimization, and all 21 `run_challenge_test.dart` tests.
- **16. Backend-Independent UI Work (Class A):** Group 2 (Live UI polish, warning banners, `tabularFigures`), Group 3 (Draft recovery banner, local/sync status chips), Group 1 (10-segment local status card, `_ReadyPage` preview, Settings sheet), Group 4 (local `Today`/`Week`/`Month` History + Detail).
- **17. Backend-Dependent UI Work (Class C/D):** `20 Joined` count, live sponsor offer/reward confirmation (`RS-41`, `RS-42`), server validation/rejection reasons (`RS-30`, `RS-31`), Leaderboard (`RS-43`), and session step/cadence for `Avg. stride`.
- **18. Priorities:**
  - **P0:** Verify `runChallengeGoalMeters` (`1 m` dev vs `15 km` prod) before release; surface `syncFailed` + Retry and `rejected` explanation; add `Finish run` confirmation/safety.
  - **P1:** Live tracking hierarchy & semantic GPS warning colours; `_ReadyPage` route preview; `_RunSharePage` local-save vs sync chips; `720×1640` Discover bottom-nav clearance.
  - **P2:** Unified `Today`/`Week`/`Month` History + Activity Detail; `Challenge Status` 10-segment card; `_RunPermissionPage` precision diagram; unified Settings sheet.
  - **P3:** First-run onboarding carousel (`12015:3074..3509`), 3-2-1 countdown, pocket-lock, leaderboard/reward confirmation (when backend ready).
- **19. Exact Source References:** `run_challenge_page.dart`, `run_tracking_page.dart`, `run_route_preview.dart`, `run_challenge_ui.dart`, `run_challenge_store.dart`, `run_tracker.dart`, `running_repository.dart`, `running_sync_coordinator.dart`, `challenge_hub_page.dart`, `official_challenge_overview.dart`, `challenge_shared_widgets.dart`, `app_theme.dart`.
- **20. Recommended First UI Phase:** **Group 2 (Live Tracking UX) + Group 3 (Completion, Recovery & Sync Status Chips)** — zero backend blockers, highest user impact.

---

## Founder Design Decisions Required
1. **Production Daily Goal:** Confirm `runChallengeGoalMeters` (`1 m` currently in `run_challenge_store.dart` for dev testing vs `1,500 m` / `15 km` over 10 days in Figma `11808:2533`).
2. **Finish Run Safety:** Approve a confirmation dialog (or hold-to-finish) when tapping `Finish run` with `>= runMinimumSaveMeters` (`RS-18`), and whether to rename `Finish run` → `End run` to match Figma `11808:2545`.
3. **Pre-Run Countdown & Pocket Lock:** Confirm whether to add a 3-2-1 countdown (`RS-12`) and pocket-lock toggle (`RS-20`).
4. **Live Screen Layout:** Approve adopting Figma `11808:2545`'s hero `ELAPSED TIME` / `Distance` hierarchy and moving `GPS accuracy (± m)` into a compact status pill.
5. **Standalone vs. Challenge Runs:** Confirm whether users can record standalone runs without auto-enrolling in the 10-day challenge.
6. **Avg. Stride Dependency:** Confirm whether to integrate session-scoped step/cadence tracking (`pedometer` / Health Connect / HealthKit) in a later phase or keep `Avg. stride` hidden/unavailable for MVP.
