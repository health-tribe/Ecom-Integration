# HEALTH TRIBE — LOCAL STORAGE CLEANUP REPORT

**Executed:** 2026-12-20 (Option B Approved Maximum Cleanup)  
**Primary Constraints:** No new backup archives created, no GitHub branches/repos touched, canonical `.git` metadata & `.dart_tool` preserved. No additional folder deletions performed during handover closure.

---

## 1. Overall Disk Recovery (`df -h`)

| Metric | Before Cleanup | Immediately After Cleanup (Scopes 1–4) | Final State (After Creating Backend `.venv`) |
|---|---|---|---|
| **Available Disk (`/`, `/System/Volumes/Data`)** | `6.1 GiB` free (`98%` used) | **`52 GiB` free (`75%` used)** | **`52 GiB` free (`75%` used)** |
| **Net Recovered Space** | Baseline | **`~45.9 GiB`** recovered | **`~45.9 GiB`** net free gained |

---

## 2. Classification & Disposition by Scope

### Scope 1 & Scope 2 — Redundant Sibling Worktrees, Clones & Archives Outside Workspace Root (`DELETE`)
Removed **35 redundant folders/zips** (`~29.39 GB` combined across Scopes 1 & 2) from the founder's home directory after verifying branches/commits existed in canonical `.git` remotes (`origin`) and running `git worktree prune` across all 4 repositories:
- Redundant sibling worktrees, duplicate clones (`health-tribe-admin-host`, `Health-Tribe-App-*`, `htt-flutter-*`, `learn-hub-*`), stage delivery folders, and historical zip bundles.

*[Founder Mac Historical Only — Preserved `384 KB` Non-Git Safety Backups Outside Repo]:*
- `~/HealthTribe-LocalBackups` (`24K`)
- `~/healthtribe-cognito-backups` (`84K`)
- `~/healthtribe-db-migration-audit` (`132K`)
- `~/healthtribe-uat-safety-20261024-205446` (`144K`)

### Scope 3 — Redundant Build Caches & Recreable Dependency Artifacts (`DELETE`)
- Deleted `~/Library/Developer/Xcode/DerivedData` (`7.2G`)
- Deleted `~/Library/Caches/CocoaPods` (`598M`)
- Deleted `canonical_repositories/app/build` (`2.7G`)
- Deleted `healthtribe_care_intelligence/{example/build,build}` & Pods (`1.63G`; tracked minimal `example/ios` skeleton `83,583` bytes retained cleanly)
- Deleted `web_admin_customer_support/node_modules` (`169M`, source retained)
- Deleted `2` untracked handover `.zip` archives (`885M`)
- **Retained (`KEEP`):** `canonical_repositories/app/.dart_tool` (`1.8G`) for immediate offline `flutter analyze` / `flutter test`.

### Scope 4 — Tracked Legacy Archives & Pre-Canonical Copies Inside Workspace Root (`DELETE` via `git rm -rf` + Selective QA Consolidation)
Committed removal of **131 redundant targets** (`8,605` files changed) in `Ecom-Integration` commit `1e48ff8d` (`main`), followed by selective consolidation of the `3.0 MB` `qa_server/` dependency in commit `d8642d88` (verified zero broken references and `14/14` QA tests + `wallet_currency_contract_test.py` passing):
- Legacy App copies removed: `Health-Tribe-App-device-qa/`, `Health-Tribe-App-integration/` *(with `qa_server/` extracted cleanly to `qa_tools/qa_server/`)*
- Redundant handover bundles & historical backups removed (recoverable via commit `1bcfbef4`): `backups/`, `Handover/`, `reference/`, `rc4_*`, `*_Deliverables/`, `Stage*`, `handover_*`, `final_topup_*`, `canonical_handover_run_v2/`, `shopify_validated_20261215.tar.gz`, `HealthTribe_*.zip*`

---

## 3. Retained Workspace Footprint (`du -sh`, Post-Cleanup & Post-`.venv`)

All retained top-level directories were audited and confirmed necessary:

| Path | Size | Classification | Justification |
|---|---|---|---|
| `canonical_repositories/app` | `3.1G` | **KEEP** | Canonical Flutter repository (`aws-production-migration` @ `edfdfb4`, includes `.dart_tool`) |
| `canonical_repositories/backend` | `1.0G` | **KEEP** | Canonical Backend repository (`local-testing` @ `15227de`, includes Python 3.12 `.venv`) |
| `canonical_repositories/admin` | `767M` | **KEEP** | Canonical Admin repository (`local_testing` @ `273c5f1`, includes `node_modules`) |
| `healthtribe_care_intelligence` | `545M` | **KEEP** | Upstream Flutter ML plugin source repo |
| `healthtribe_engagement` | `138M` | **KEEP** | Upstream Flutter Engagement plugin source repo |
| `shopify` | `45M` | **KEEP** | Upstream Shopify middleware source + `.venv` (`148` offline tests) |
| `uniware_shiprocket` | `15M` | **KEEP** | Upstream Uniware & Shiprocket source/contract repo (`132` standalone tests) |
| `customer_support` | `11M` | **KEEP** | Upstream Customer Support source package (`200` standalone tests) |
| `web_admin_customer_support` | `3.0M` | **KEEP** | Support Web Admin upstream source |
| `qa_tools`, `patches`, `canonical_integration_kit`, `phase6_contracts`, root docs | `< 5M` | **KEEP** | Canonical docs, consolidated QA server (`qa_tools/qa_server/` `~3.0 MB` restored from `1bcfbef4`), QA harness (`14/14` passing), and integration contracts |

---

## 4. Post-Cleanup Functionality Verification

All retained repositories passed post-cleanup & post-reconciliation checks:
- **Admin:** `tsc` (`0` errors), `vitest` (`165/165` pass), `vite build` (pass).
- **Flutter App:** `flutter analyze lib test` (`0` issues), `api_environment_test.dart` (`17/17` pass), `-t dev_flavor` (`28/28` pass), `-x dev_flavor` (`1,158` pass, `3` pre-existing/env failures, `2` `:8765` skips).
- **Backend:** `.venv` Python 3.12.16 OpenAPI (`1,096` paths / `1,521` all-flag ops), non-DB unit/CHIA/AWS/OTP suite (`125` pass, `10` conditional skips, `0` fail), offline commerce suite (`22` pass, `34` skips).
- **Standalone Python Suites:** `uniware_shiprocket` (`132/132` pass), `customer_support/tests` (`200/200` pass), `shopify` offline (`148/148` pass).
