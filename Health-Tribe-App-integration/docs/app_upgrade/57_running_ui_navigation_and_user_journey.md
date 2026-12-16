# Running Challenge — Navigation & Complete User Journey

**Date:** 2026-12-15  
**Scope:** Flutter Running Challenge (`RunChallengePage`, `RunTrackingPage`, `RunRoutePreview`, `RunChallengeUi`, `RunningSyncCoordinator`)  
**Status:** Read-only UI/UX & Navigation Audit (no source code modified)

---

## 1. Primary Happy-Path Navigation Flow

```text
Discover Tab (homepage / discover_challenges_screen)
  └─ Tap `localRunChallengeCard` ("Run your way")
       └─ challenge_experience.dart:26 (LocalChallengePromotion.running)
            └─ RunChallengePage (accountId)
                 ├─ [Tap "Start Day N" / "Resume run"] ──► _ReadyPage
                 │    ├─ [Tap "Edit destination"] ──────► _RunPlacePicker (returns RunPlace)
                 │    ├─ [Tap "Privacy zones"] ─────────► _PrivacyPage (edits List<RunPrivacyZone>, hideMap)
                 │    ├─ [Permission != ready] ─────────► OS Prompt OR _RunPermissionPage
                 │    └─ [Tap "Start run" / "Resume"] ──► RunTrackingPage (GPS active)
                 │         ├─ [Tap "Pause run" / "Resume run"] (in-place state toggle)
                 │         ├─ [Tap "Line only" / "Show map"] (in-place map toggle)
                 │         └─ [Tap "Finish run"] ───────► pops RecordedRun?
                 │              └─ RunChallengePage._saveRun(run)
                 │                   ├─ saves locally (RunChallengeStore)
                 │                   ├─ triggers RunningSyncCoordinator / RunningQueue
                 │                   └─ pushes _RunSharePage (Activity Summary & Sharing)
                 │                        ├─ [Tap "Add photo"] ──► _RunPhotoReview
                 │                        └─ [Tap "Post" / "Save privately"] ──► pops to RunChallengePage
                 └─ [Tap completed day cell] ──► _RunFeed (Day / History View)
                      └─ [Tap "Review sharing"] ──► _RunSharePage
```

---

## 2. Standalone Running Status

- **Current State:** Standalone running (outside the 10-day `Run your way` challenge) is **NOT separated** in the UI. Entering `RunChallengePage` and completing a first run automatically sets `_joined = DateTime.now()` (`startsChallenge: _joined == null`).
- **Backend/Product Note:** Per `migration_memory.md` (Revision 6), eligibility of runs recorded outside challenges remains an open confirmation item.

---

## 3. Alternative Journeys

| Scenario | Actual Code Behaviour | UX / Navigation Gap |
|---|---|---|
| **Already enrolled** | `_load()` restores `_joined`, `_runs`, `_zones`, `_destination`, `_hideMap`; shows `Day N of 10` and `Start Day N`. | No visual `Challenge Status` progress bar matching Figma `11808:2533` (`3 / 15 km` 10-segment bar). |
| **Not enrolled** | Shows `localRunChallengeCard` in Discover; tapping opens `RunChallengePage` with `Day 1 of 10`; joining is implicit when the first run is saved. | No explicit "Join Challenge" step or first-run onboarding (`12015:3074..3509`). |
| **Recording offline** | `RunTracker` records to Hive (`running_v1`) + `SharedPreferences` without network; `finish()` marks `RunState.pendingSync`. | Active and summary screens do not surface a clear "Saved offline · Pending sync" indicator. |
| **Returning to active run** | Single-active-run lock (`_recordingAccounts`) prevents a second tracker; `RunTrackingPage` stays mounted while recording (`PopScope(canPop: _leaving)`). | If user backgrounds app and taps launcher icon, OS restores `RunTrackingPage`; no home-widget deep link back to active run. |
| **Recovering interrupted run** | `_load()` detects `_draft != null` (not yet in `_runs`); `RunChallengePage` CTA switches to `Resume run` -> `_ReadyPage(recover: true)` -> `RunTrackingPage(draft: _draft)`. | No prominent top-of-dashboard recovery banner explaining unsaved/interrupted distance before tapping CTA. |
| **Denied location permission** | `_ReadyPage` shows permission status; tapping opens OS prompt or `_RunPermissionPage` with `Open app settings`. | On `11808:2541`, Figma shows a visual precision diagram + numbered 2-step guide; Flutter lacks the map diagram. |
| **Weak GPS** | `RunTracker` sets `error = 'Weak GPS signal'` when `accuracy > 20 m` or `>= 10s` without fix; `RunTrackingPage` shows status text in top panel. | Uses same green `runMapColor` background as healthy GPS instead of semantic warning styling. |
| **Insufficient recorded distance** | `_end()` checks `_tracker.meters < runMinimumSaveMeters`; shows `AlertDialog('Discard this run?')` -> `Keep running` or `Discard`. | Note: `runMinimumSaveMeters` is currently `1` in `run_challenge_store.dart:271` (dev/testing value). |
| **Pending synchronization** | `RunningSyncCoordinator` retries `pendingSync` / `syncFailed` sessions on startup, resume, and connectivity restore. | `RunChallengePage` and `_RunFeed` do not display `RunningSyncStatus` (`pending`, `syncing`, `failed`, `synced`). |
| **Rejected activity** | `RunningQueue` marks `RunState.rejected` when `RunReceipt.isRejected` is true. | No UI badge or explanation is shown to the user in `_RunFeed` when a run is rejected. |
| **Completes daily target** | `_progress.completedDays` adds the day; timeline cell highlights green. | No dedicated daily target achieved banner or celebration feedback. |
| **Completes full challenge** | `_progress.complete` (`10/10` days) becomes `true`. | No dedicated 10/10 challenge completion view or reward eligibility transition. |

---

## 4. Navigation Dead Ends, Friction & Back-Button Audit

1. **Unnecessary intermediate tap for quick start:** Starting a run always routes `Discover` -> `RunChallengePage` -> `_ReadyPage` -> `RunTrackingPage` (3–4 taps). `_ReadyPage` is valuable for destination/privacy setup, so keeping it as a fast-confirm sheet or pre-run screen with remembered defaults is optimal.
2. **One-tap Finish Risk (`RunTrackingPage`):** When `meters >= runMinimumSaveMeters`, tapping `Finish run` immediately calls `_tracker.finish()` with **no confirmation dialog** (unlike `< runMinimumSaveMeters` which shows `Discard this run?`). An accidental tap ends the run.
3. **Inconsistent Back-Button Behaviour (`PopScope`):** `RunTrackingPage` sets `showBack: false` and `PopScope(canPop: _leaving)`, which correctly blocks accidental back navigation, **but** gives no toast/hint when the user presses Android system back while running (users may think the back gesture is frozen).
4. **No Unified History Entry Point:** `_RunFeed` is only reachable by tapping a specific day cell in the 10-day timeline; there is no unified "All Runs / History" list (Today / Week / Month).
5. **No Unified Running Settings Entry Point:** Privacy zones (`_PrivacyPage`), destination (`_RunPlacePicker`), and home widget setup (`WidgetSetupScreen`) are scattered across `_ReadyPage` and `_RunChallengePage` rather than also having a single settings icon in `RunChallengePage`'s AppBar.
6. **Account Switch Safety (Preserved):** `RunTrackingPage.build()` watches `walletAccountProvider` and automatically pauses + removes route if the signed-in account changes (`run_tracking_page.dart:133-140`). This must remain untouched.
