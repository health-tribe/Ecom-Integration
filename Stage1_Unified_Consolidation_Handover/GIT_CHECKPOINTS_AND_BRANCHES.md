# GIT CHECKPOINTS AND BRANCHES

## 1. Canonical Repositories (Stage 1 Consolidated Branches)

### Flutter App (`canonical_repositories/app`)
- **Upstream Remote:** `https://github.com/health-tribe/Health-Tribe-App.git` (`origin/aws-production-migration` untouched @ `ecca6fa4dcc73c5e4a1f5f5e19dfc40cadbe2dcb`)
- **Stage 1 Integration Branch:** `integrate/healthtribe-unified-stage1`
- **Commit History (`ecca6fa..HEAD`):**
  1. `39b7f98` — `chore(stage1-checkpoint-a): consolidate Customer Care (17 entrypoints), Care Intelligence (62), Discover & Engagement (80)`
  2. `587761d` — `chore(stage1): Checkpoint B - merge Stage 1A Run/GPS with OSM map and HealthSync wiring`
  3. `9a06792` — `chore(stage1): Checkpoint C - merge Stage 1B KliK/YAP, Shared ML, YAP branding, and close 7 review findings`
  4. `3be9e87` — `chore(stage1): Checkpoint D - repair iOS/Android widgets, privacy isolation & asset LRU`
  5. `8762554` — `chore(stage1): Checkpoint E - unify session teardown, notification/deep-link routing security & TimeStateService`
  6. `a8ec92d` — `fix(ios): unwrap UNNotificationRequest in OneSignalNotificationServiceExtension for signed Xcode build`
  7. `874f2e8` — `chore(ios): lock CocoaPods MLKit & OneSignal extension project wiring for unified dev build`

### Web Admin (`canonical_repositories/admin`)
- **Upstream Remote:** `https://github.com/health-tribe/learn-hub.git` (`origin/local_testing` untouched @ `3b9c131657c2fef2a3551d7cdbd9218131a3eaa9`)
- **Stage 1 Integration Branch:** `integrate/healthtribe-admin-stage1`
- **Commit History (`3b9c131..HEAD`):**
  1. `4da7ad1` — `feat(support-admin): mount CustomerSupportAdminPlugin under /support-admin/* with single-flight 401 refresh` (cherry-pick of `a2e3f8d`)
  2. `6e75ea3` — `fix(support-auth): enforce host authGeneration isolation, AbortController cancellation, and origin allowlist` (cherry-pick of `38dd05b`)

### Canonical Backend (`canonical_repositories/backend` — READ-ONLY)
- **Upstream Remote:** `https://github.com/health-tribe/htt-flutter.git`
- **Branch / HEAD:** `local-testing` @ `e0ccb6138f527ae1b7205e16407254b52532fd8e` (Zero local modifications).

---

## 2. Preserved Origin Worktrees (Untouched by Stage 1)
| Worktree Path | Branch | Exact HEAD Commit | Correction vs Prior Index |
|---|---|---|---|
| `/Users/nirmalapanchole/health-tribe-integrations` | `main` | `adb67cfb24e495ab1632704712bc6be25b5a3dfb` | Current |
| `/Users/nirmalapanchole/health-tribe-run-optimization` | `feature/stage1a-run-optimization` | `2f882702b08e9487b7b6ca789848b435992a2cc8` | Corrected from stale `7276cfd` in earlier index |
| `/Users/nirmalapanchole/health-tribe-klik-optimization` | `feature/stage1b-klik-ai-optimization` | `1d08992db2815880bd83a426647a0a2cbfea9536` | Corrected from stale `4e08124` in earlier index |
| `/Users/nirmalapanchole/health-tribe-admin-host` | `integrate/customer-support-admin-host` | `38dd05bf102b235f3440abf07684e7a37d9da749` | Current |
| `/Users/nirmalapanchole/health-tribe-partner-demo` | `demo/partner-iphone-ready` | `9971e4e` | Preserved demo snapshot (not promoted to canonical) |
| `/Users/nirmalapanchole/health-tribe-discover-product-wt` | `feat/discover-product-journey` | `27e2a80` (base already in `ecca6fa`) | Already upstream |

**Remote Push Policy:** Zero remote pushes, PRs, or canonical branch rewrites were performed.
