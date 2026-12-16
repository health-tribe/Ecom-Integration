# Running Challenge — Phased UI Implementation Plan

**Date:** 2026-12-15  
**Prerequisite:** Founder review and explicit approval before any source code edit.  
**Protected Systems:** GPS engine (`RunTracker`), sampling/filtering/distance math, `RunChallengeStore`, `RunningQueue`, `RunningSyncCoordinator` sync logic, auth/account isolation, backend/admin/DB.

---

## Recommended Implementation Order

**Group 2 (Live Tracking UX) → Group 3 (Completion, Recovery & Sync States) → Group 1 (Overview, Hero & Ready Screen) → Group 4 (History & Activity Details) → Group 5 (Progress, Streaks, Rewards & Sharing)**

Rationale: Group 2 and Group 3 are **100% Class A (backend-independent)** and directly improve the core active-run and post-run experience that was just physically tested, with minimal regression risk.

---

## Group 1 — Discovery Card, Details, Enrollment & Dashboard
- **Target Screens:** `RS-01`, `RS-02`, `RS-03`, `RS-04`, `RS-05`, `RS-06`, `RS-50`.
- **Files Requiring Changes:** `run_challenge_page.dart`, `run_challenge_ui.dart`, `challenge_shared_widgets.dart`.
- **Reusable Components:** `RunPage`, `RunPanel`, `RunButton`, `RunHeading`, `LocalChallengeHero`, `DiscoverChallengeCard`.
- **New Widgets:** `_RunChallengeStatusCard` (10-segment progress bar matching `11808:2533`), `_RunSettingsSheet` (linking Privacy, Destination, Widget setup).
- **Required Figma Assets:** `mascot_run_kettlebell__12284_25518.svg` (already integrated), `assets/images/run.svg` (reused).
- **Providers / Backend:** `walletAccountProvider`, `discoverChallengesProvider` (optional `OfficialChallengeOverview` for offer/social proof; keep local fallback).
- **Complexity & Risk:** Medium complexity; Low–Medium regression risk (keep `_load()`, `_save()`, and `localRunChallengeCard` contract intact).
- **Tests:** Widget tests for enrolled/unenrolled states, 10-segment progress bar, and settings navigation; physical check on `720×1640` Discover bottom-nav clearance.

## Group 2 — GPS Readiness, Permissions, Live Tracking & Controls
- **Target Screens:** `RS-07`..`RS-24` (excluding GPS engine changes).
- **Files Requiring Changes:** `run_challenge_page.dart` (`_ReadyPage`, `_RunPermissionPage`), `run_tracking_page.dart`, `run_challenge_ui.dart`.
- **Reusable Components:** `RunPage`, `RunPanel`, `RunButton`, `RunMetric`, `LiveRunMap`, `RunRoutePreview`, `RunTracker` (unchanged).
- **New Widgets:** `_GpsStatusBanner` (semantic green/amber/red states), `_PrecisionDiagramCard` (using `RunRoutePreview` on `_RunPermissionPage`), optional `_CountdownOverlay` (if founder approves `RS-12`).
- **Required Figma Assets:** Existing `run.svg` / `RunRoutePreview` vector painter (no new PNGs).
- **Providers / Backend:** None (`walletAccountProvider` account-switch guard preserved).
- **Complexity & Risk:** Medium complexity; Low–Medium regression risk (keep `_elapsedNotifier` and `ListenableBuilder` isolation intact).
- **Tests:** Widget tests for warning/lost GPS banner colours, `tabularFigures` metric hierarchy, `Finish run` confirmation (if approved), `PopScope` feedback, and small-screen (`720×1640`) overflow checks.

## Group 3 — Completion, Summary, Offline/Sync States & Recovery
- **Target Screens:** `RS-25`..`RS-33`.
- **Files Requiring Changes:** `run_challenge_page.dart` (`_RunSharePage`, `_RunChallengePageState`), `running_sync_coordinator.dart` (read-only UI binding only).
- **Reusable Components:** `RunPage`, `RunPanel`, `RunButton`, `RunRoutePreview`, `RunningSyncCoordinator`.
- **New Widgets:** `_RunSyncStatusChip` (`Saved locally`, `Syncing`, `Sync failed + Retry`, `Synced`, `Validation pending`, `Rejected`), `_DraftRecoveryBanner`.
- **Required Figma Assets:** `mascot_run_monster__12284_25476.svg` (already integrated in `_RunSharePage`).
- **Providers / Backend:** `runningSyncCoordinatorProvider`; `RunReceipt.validationStatus` / rejection reason when backend provides them.
- **Complexity & Risk:** Low–Medium complexity; Low regression risk.
- **Tests:** Widget tests for offline saved chip, `syncFailed` retry button triggering `syncNow()`, `rejected` explanation badge, and draft recovery banner.

## Group 4 — Running History, Activity Details & Map Previews
- **Target Screens:** `RS-34`, `RS-35`, `RS-36`.
- **Files Requiring Changes:** `run_challenge_page.dart` (extract `_RunFeed` & new `_RunHistoryPage` / `_RunDetailPage` into dedicated files under `lib/features/challenges/presentation/`).
- **Reusable Components:** `RunPage`, `RunPanel`, `RunRoutePreview`, `RunChallengeStore.recoverHistory()`.
- **New Widgets:** `RunHistoryPage` (Today / Week / Month grouping from local `List<RecordedRun>`), `RunActivityDetailPage` (full stats, `showMapGeography` toggle, sync/validation status).
- **Required Figma Assets:** `mascot_run_kettlebell__12284_25518.svg` (empty state).
- **Providers / Backend:** Local `RunChallengeStore` works immediately (Class A); optional merge with `RunningRepository.history()` / `detail()` (Class C).
- **Complexity & Risk:** Medium complexity; Low regression risk (read-only over `RecordedRun` list).
- **Tests:** Widget tests for Today/Week/Month grouping, multi-run-per-day totals, empty history, and privacy-zone-trimmed route preview.

## Group 5 — Progress Calendar, Streaks, Rewards, Leaderboard & Sharing
- **Target Screens:** `RS-37`..`RS-45`.
- **Files Requiring Changes:** `run_challenge_page.dart` (`_dayCell`, `_runOffer`, `_RunPhotoReview`, `_RunSharePage`).
- **Reusable Components:** `RunPanel`, `RunButton`, `UniversalRewardClaimDialog` (only if backend reward contract confirmed).
- **New Widgets:** `_DayTimelineTile` (photo thumbnail + mood/completion badge), `_ChallengeCompletionBanner`.
- **Required Figma Assets:** Existing challenge timeline SVGs (`timeline_picture_icon__12031_4260.svg` / `timeline_photo_icon__12031_4269.svg` after `flutter_svg` mask test) or existing `challenge_shared_widgets.dart` SVG.
- **Providers / Backend:** `OfficialChallengesService`, `walletProvider`, `StoryService`; Leaderboard & Reward Confirmation (`RS-42`, `RS-43`) **deferred** until backend contracts are verified.
- **Complexity & Risk:** Medium–High complexity; Medium regression risk (privacy/sharing & reward gating).
- **Tests:** Widget tests ensuring private/selfie privacy defaults never auto-post, and no coin awards render without backend confirmation.
