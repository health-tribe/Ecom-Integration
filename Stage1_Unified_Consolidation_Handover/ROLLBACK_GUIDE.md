# Stage 1 Unified Consolidation — Rollback Guide

## Safety Rules Before Rolling Back
- Never delete preserved reference commits, worktrees, or interactive QA state backups.
- Never run `git reset --hard` on dirty trees without inspecting `git status` first.
- All Stage 1 consolidation work lives exclusively on dedicated local integration branches (`integrate/healthtribe-unified-stage1` and `integrate/healthtribe-admin-stage1`). Upstream canonical branches (`aws-production-migration`, `local_testing`, `local-testing`) were **not modified** and **nothing was pushed remotely**.

---

## 1. Authoritative Branch & Commit Inventory

| Repository | Location | Branch | Stage 1 Final Commit | Pre-Consolidation Baseline |
|---|---|---|---|---|
| Canonical Flutter App | `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app` | `integrate/healthtribe-unified-stage1` | `874f2e8` | `aws-production-migration` @ `ecca6fa4dcc73c5e4a1f5f5e19dfc40cadbe2dcb` |
| Canonical Web Admin | `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin` | `integrate/healthtribe-admin-stage1` | `6e75ea3` | `local_testing` @ `3b9c131657c2fef2a3551d7cdbd9218131a3eaa9` |
| Canonical Backend (Read-Only) | `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/backend` | `local-testing` | `e0ccb6138f527ae1b7205e16407254b52532fd8e` (unmodified) | Unmodified |

### Preserved Upstream Checkpoints (Untouched)
- Main Mac integration host: `adb67cfb24e495ab1632704712bc6be25b5a3dfb`
- Run/GPS Stage 1A source: `2f882702b08e9487b7b6ca789848b435992a2cc8`
- KliK AI/ML Stage 1B source: `1d08992db2815880bd83a426647a0a2cbfea9536`
- Hardened Web Admin source: `38dd05bf102b235f3440abf07684e7a37d9da749`
- Isolated Partner Demo branch: `demo/partner-iphone-ready` @ `9971e4e` (`~/health-tribe-partner-demo`)

---

## 2. Granular Checkpoint Rollback (Flutter App)

Checkpoints inside `canonical_repositories/app` (`integrate/healthtribe-unified-stage1`):
1. `39b7f98` — Checkpoint A: Customer Care (17 entry points), Care Intelligence, Engagement, Discover/Commerce, reproducible `api_endpoints.example.dart`.
2. `587761d` — Checkpoint B: Stage 1A Run/GPS + OSM `RunGeographicMap` + `HealthSyncService` GPS run-window loader.
3. `9a06792` — Checkpoint C: Stage 1B KliK/YAP + shared ML + all 7 review security/reliability findings.
4. `3be9e87` — Checkpoint D: Widget repair (iOS Swift, Android Kotlin providers, Flutter widget services, AndroidManifest `exported="false"`).
5. `8762554` — Checkpoint E: Notification & session security (`AuthSessionCleanupCoordinator`, `NavigationIntentResolver`, `TimeStateService`).
6. `a8ec92d` — Checkpoint G1: `NotificationService.swift` OneSignal optional unwrap fix for Xcode iOS dev build.
7. `874f2e8` — Checkpoint G2: Lock `ios/Podfile.lock` & `ios/Runner.xcodeproj/project.pbxproj` MLKit/OneSignal CocoaPods wiring.

### Step back one checkpoint cleanly (preserving history via revert)
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app
# Example: revert only Checkpoint E + G while keeping Checkpoints A-D intact
git revert --no-edit 874f2e8 a8ec92d 8762554
```

### Reset local integration branch back to clean canonical baseline (`ecca6fa`)
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app
git checkout aws-production-migration
# Or reset the integration branch itself:
git checkout integrate/healthtribe-unified-stage1
git reset --hard ecca6fa4dcc73c5e4a1f5f5e19dfc40cadbe2dcb
```
Note: `lib/core/constants/api_endpoints.dart` is gitignored and generated from `lib/core/constants/api_endpoints.example.dart` via `./scripts/setup_dev_endpoints.sh`.

---

## 3. Granular Rollback (Web Admin Host)

Commits inside `canonical_repositories/admin` (`integrate/healthtribe-admin-stage1`):
1. `4da7ad1` — Support Admin host plugin + Customer Support routes & guards.
2. `6e75ea3` — Session isolation, auth/token generation separation, single-flight refresh, cross-tab isolation, origin allowlists & download/stream cancellation.

### Revert only the session-isolation hardening commit
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin
git revert --no-edit 6e75ea3
```

### Reset local Admin integration branch back to clean `local_testing` baseline (`3b9c131`)
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin
git checkout local_testing
# Or reset the integration branch:
git checkout integrate/healthtribe-admin-stage1
git reset --hard 3b9c131657c2fef2a3551d7cdbd9218131a3eaa9
```

---

## 4. Re-Applying Portable Patches from Handover Bundle

If starting from a fresh canonical checkout (`ecca6fa` for Flutter, `3b9c131` for Admin):
```bash
# Flutter App
cd canonical_repositories/app
git checkout -b integrate/healthtribe-unified-stage1 ecca6fa4dcc73c5e4a1f5f5e19dfc40cadbe2dcb
git am ../Stage1_Unified_Consolidation_Handover/patches/flutter_app/*.patch

# Web Admin
cd ../admin
git checkout -b integrate/healthtribe-admin-stage1 3b9c131657c2fef2a3551d7cdbd9218131a3eaa9
git am ../Stage1_Unified_Consolidation_Handover/patches/web_admin/*.patch
```

---

## 5. Preserved Interactive QA State Checksums

Automated tests use isolated ephemeral databases/temp directories. The founder's interactive QA state must match these baseline SHA-256 checksums:
- `Health-Tribe-App-device-qa/qa_server/qa_commerce_state.json`: `8cac814d88232e5cf13f5b4adb09afb3be637380d7964293b52a19164eae7439`
- `Health-Tribe-App-device-qa/qa_server/qa_health_state.json`: `49bd7c2c0f815493bb08690c55ec9ad27b2071f2f73d913e203785c47ce964f4`
- `Health-Tribe-App-device-qa/qa_server/qa_device_uat.db`: `82e8f090cdd28d963ea34e2588a0966e032b3f689268e85537c387d6eeac33da`
- `Health-Tribe-App-device-qa/qa_server/qa_forme_demo.json`: `1400509a02181e394693ea67b009c46594eac8cc4f6fed71372d0c92b7377c4f`
