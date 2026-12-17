# Running Challenge — Figma-to-Flutter Gap, Mobile & UX Review

**Date:** 2026-12-15  
**Figma References Inspected:** `11808:2533` (Overview), `11808:2537` (Ready), `11808:2541` (Permissions), `11808:2545` (Active), `11808:2549` (Privacy), `11808:2553` (Summary), plus manifest refs `11839:10424`, `11808:2557`, `11811:2876`, `11817:2901`, `11817:2958`, `12015:3074..3509`.  
**Mobile Device Checked:** `24116RNC1I` (Android 16, `720×1640` physical resolution) — `device_current.png` captured on Discover tab (`com.healthtribe.app/.MainActivity`). Remaining in-run screens on device: `NOT_VERIFIED_ON_DEVICE (founder interaction required)`.

---

## 1. Screen-by-Screen Figma vs. Flutter Gaps

1. **Discovery Card (`RS-01`, `device_current.png` vs `11808:2533`):**
   - *Observed on device:* `Run your way` card renders cleanly with `#FFFBDE` hero background, Kettlebell mascot, and `10 days` pill.
   - *Gaps:* Displays `Run 1 m daily for 10 days.` / `run 1 m daily goal` due to `runChallengeGoalMeters = 1` in `run_challenge_store.dart:270` (dev testing constant). Floating bottom nav (`Klik`, `Discover`, `Stories`, `Profile`) overlaps the lowest card on `720×1640`.
2. **Overview / Dashboard (`RS-02`, `RS-05` vs `11808:2533`):**
   - *Gaps:* Missing `20 Joined` social-proof row (`C`), missing green `CHALLENGE STATUS` card with 10-segment progress bar (`A` for local progress / `C` for server total), and timeline day cells lack mood/photo collage previews (`11808:2533`). `LocalChallengeHero` now uses canonical `mascot_run_kettlebell__12284_25518.svg`.
3. **Ready to Run (`RS-07` vs `11808:2537`):**
   - *Gaps:* Figma `11808:2537` shows a full-width `RunRoutePreview` card of the destination/privacy zone + `Home privacy zone is active` card + `Location privacy settings >` link above `Start run`. Flutter `_ReadyPage` lacks the visual route/zone preview card on this screen.
4. **Permissions (`RS-08`, `RS-09` vs `11808:2541`):**
   - *Gaps:* Figma `11808:2541` includes a top map-circle precision visual (`Your privacy zones stay protected.`) above the 2 numbered steps; Flutter `_RunPermissionPage` shows text-only instructions.
5. **Live Tracking (`RS-13`, `RS-14`, `RS-15` vs `11808:2545`):**
   - *Gaps:*
     - Figma `11808:2545` elevates a **hero centered `ELAPSED TIME` (`00:09:00`) card** (`You're building your 15 km journey`), followed by a clean 2×2 grid (`Distance`, `Average pace`, `Current pace`, `GPS accuracy`).
     - Flutter `RunTrackingPage` places `LiveRunMap` in the top status banner (`FractionallySizedBox 0.62 / 0.38`) and shows `Distance` + `Elapsed time` side-by-side, plus `Avg. stride (unavailable)` below.
     - Button label is `Finish run` in Flutter vs `End run` in Figma `11808:2545`.
     - Raw `GPS accuracy` (`± N m`) is shown prominently to all users instead of a subtle/collapsible status pill.
6. **Completion / Summary (`RS-32`, `RS-33`, `RS-45` vs `11808:2553`):**
   - *Gaps:* Flutter `_RunSharePage` now includes `runMonsterSvg` and `Line only` / `Show map` toggle, and matches the 3-option radio list (`Standard map`, `Hide map completely`, `Private only`), **but** does not yet separate **"Saved locally"** vs **"Sync pending/synced"** vs **"Server validation"** vs **"Challenge credit"** status chips.
7. **Privacy Controls (`RS-46` vs `11808:2549`):**
   - *Gaps:* Minor layout/copy polish only (`Hide map completely` switch card + offset-circle `RunRoutePreview`).

---

## 2. Live Running Screen Detailed Review (Section 11)

- **Primary Hierarchy Recommendation:** Make **Distance (`km`)** and **Elapsed Time (`HH:MM:SS`)** the hero metrics with `FontFeature.tabularFigures()` for outdoor readability while moving; keep **Average Pace** and **Current Pace** in a secondary 2-column row; keep **GPS accuracy (`± m`)** in a compact status chip (or expandable diagnostics) rather than a primary metric tile.
- **Route Map & Controls:** `LiveRunMap` supports drag/pinch/double-tap re-center and `Line only` / `Show map` toggle without touching GPS recording. On `720×1640` small Android screens, `FractionallySizedBox(widthFactor: 0.38)` leaves a narrow ~120dp map strip; a collapsible or full-width map card improves glanceability.
- **One-Handed Usability & Touch Protection:** Bottom `Pause run` + `Finish run` (`52 px` height) are thumb-reachable; `PopScope(canPop: _leaving)` blocks accidental back swipes, **but** adding a confirmation dialog (or hold-to-finish) for `Finish run` when `meters >= runMinimumSaveMeters` and an optional pocket-lock toggle is recommended (subject to founder approval).
- **Outdoor Sunlight Readability:** `#202321` on `#FFFFFF` / `#EDFCEF` provides strong contrast; GPS warning/lost states should shift from green `runMapColor` to high-contrast amber (`#FFF4AE` / `#904A00`) or red (`#FB3748`).

---

## 3. Completion, History & Map Experience (Sections 12–13)

- **Completion Experience:** Clearly separate:
  1. **Local Save (`RecordedRun` in Hive/SharedPreferences):** Immediate & offline-safe.
  2. **Backend Sync (`RunningSyncCoordinator`):** `Pending sync` / `Syncing` / `Sync failed (Retry)` / `Synced`.
  3. **Server Validation (`RunReceipt.validationStatus`):** `Validation pending` / `Accepted` / `Rejected`.
  4. **Rewards (`OfficialChallengeOverview`):** Never display earned coins before backend confirmation.
  5. **Selfie & Sharing:** Preserve account privacy defaults; never auto-publish to public feed on selfie attachment.
- **Running History & Analytics:**
  - Currently only day-filtered `_RunFeed` exists (`_RunChallengePageState._openDay`).
  - **Supported locally today:** Multiple activities per day, per-run distance/duration/pace, public route preview (`RunRoutePreview`), and local timeline calendar (`10 days`).
  - **Proposed enhancements (no local/backend aggregation UI yet):** Unified Running History (`Today` / `Week` / `Month`), weekly distance chart, personal bests, and server-synced `RunningRepository.history()` / `detail()` binding.

---

## 4. Responsive Design & Accessibility (Section 14)

- **Small Android (`720×1640` observed on `24116RNC1I`):**
  - Discover screen: floating bottom nav overlaps lowest card (`device_current.png`).
  - `RunTrackingPage`: `FractionallySizedBox(0.62 / 0.38)` can wrap long status/geofence text tightly at large system font scales (`textScaleFactor >= 1.3`).
- **Large Font Scaling:** `RunButton` (`minimumSize: Size(0, 52)`) expands vertically, which is safe, whereas fixed-height `RunRoutePreview(height: 164)` is fine, and `LocalChallengeHero` already handles `MediaQuery.textScalerOf(context).scale(22) > 30`.
- **Screen Reader & Touch Targets:** `LiveRunMap` has `Semantics(label: ...)`; `TextButton.icon` (`Line only` / `Show map`) and timeline `_dayCell` tiles should verify `>= 48×48 dp` tap targets.
- **iOS Verification:** Physical iOS safe-area, notch/Dynamic Island, and `_NativeMap` snapshot behaviour remain `NOT_VERIFIED_ON_DEVICE (no physical iOS test executed)`.

---

## 5. Backend Independence Classification (Section 15)

- **Class A (Ready with existing Flutter data — can start immediately):**
  - UI polish on `RunChallengePage` (Challenge Status local progress bar, `_ReadyPage` route/zone preview, `_RunPermissionPage` precision diagram), `RunTrackingPage` metric hierarchy + `tabularFigures` + warning banner styling, `_RunSharePage` local-save & sync-status chips, unified local Running History (`Today`/`Week`/`Month`), empty/loading skeleton states, and `RunningSyncCoordinator` status banner.
- **Class B (Isolated mock fixtures):**
  - Validation-pending / Rejected activity UI states, 10-segment official streak/offer preview cards.
- **Class C (Requires existing API response wiring):**
  - `RunningRepository.history()` / `detail()` server history merge, `OfficialChallengeOverview` live goal/offer binding.
- **Class D (Requires backend contract clarification):**
  - Server rejection reason codes, session-scoped step/cadence source for **Avg. stride**, leaderboard endpoint, and coin/reward confirmation ledger.
- **Class E (Requires founder design approval):**
  - 3-2-1 pre-run countdown, hold/confirm on `Finish run`, pocket-lock toggle, standalone vs challenge run UX, and `runChallengeGoalMeters` production target vs `1 m` dev constant.
