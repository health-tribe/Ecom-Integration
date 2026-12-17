# GIT CHECKPOINTS AND BRANCHES (STAGE 1 DEVICE CLOSURE)

## 1. Canonical Flutter App (`canonical_repositories/app`)
- **Branch:** `integrate/healthtribe-unified-stage1` (branched from `aws-production-migration` @ `ecca6fa4dcc73c5e4a1f5f5e19dfc40cadbe2dcb`)
- **Upstream Remote Branch:** Untouched (`0` remote pushes)
- **Complete Commit Log (`ecca6fa..HEAD`):**
  1. `39b7f98` — Checkpoint A: Customer Care (17 entry points), Care Intelligence (62), Discover/Commerce & Engagement (80)
  2. `587761d` — Checkpoint B: Stage 1A Run/GPS (`2f882702`), OSM `RunGeographicMap` & `HealthSyncService` GPS run-window loader
  3. `9a06792` — Checkpoint C: Stage 1B KliK/YAP (`1d08992d`), YAP branding & all 7 review findings closed
  4. `3be9e87` — Checkpoint D: Immediate iOS/Android widget repairs & dead provider removal
  5. `8762554` — Checkpoint E: Unified session teardown, deep-link security & `TimeStateService`
  6. `a8ec92d` — Checkpoint G1: `OneSignalNotificationServiceExtension/NotificationService.swift` unwrap fix
  7. `874f2e8` — Checkpoint G2: Lock `ios/Podfile.lock` & `ios/Runner.xcodeproj/project.pbxproj` CocoaPods MLKit/OneSignal wiring
  8. `e76d098` — Session Teardown Race, Widget Transition Isolation & `TimeStateService.nextLocalMidnight()` Calendar DST Fix
  9. `c20277c` — iOS `Info.plist` `NSAllowsLocalNetworking` ATS rule for physical LAN QA connectivity
  10. `1a4375a` — KliK UI: Remove redundant top 5-tab pill bar; default to `Your Insights` with floating **Run** button above bottom nav bar
  11. `1a37ee2` — KliK UI: Add **Trek** (Coming Soon) and **Ping** (Workout Buddy Nudge local preview) buttons alongside **Run** in `_KlikFloatingActionDock`
  12. `e0bd193` — KliK UI: Stack **Ping / Trek / Run** floating action dock vertically on bottom-right above bottom nav bar
  13. `4e3db94` — KliK UI: Replace vertical dock with interactive 360° circular thumb-scroll hover wheel (`Run / Trek / Ping`)

## 2. Canonical Web Admin Host (`canonical_repositories/admin`)
- **Branch:** `integrate/healthtribe-admin-stage1` (branched from `local_testing` @ `3b9c131657c2fef2a3551d7cdbd9218131a3eaa9`)
- **HEAD:** `6e75ea3` (`4da7ad1` + `6e75ea3`)

## 3. Read-Only & Preserved Sibling Checkpoints (Untouched)
- `canonical_repositories/backend` (`local-testing`): `e0ccb6138f527ae1b7205e16407254b52532fd8e` (Read-Only)
- Partner Demo (`~/health-tribe-partner-demo`, `demo/partner-iphone-ready`): `9971e4e` (Preserved)
- Stage 3 Agent 4 branches (`feature/stage3-dynamic-configuration`, `feature/stage3-admin-configuration`): Untouched & unmerged
