# CANONICAL WORKSPACE REGISTRY

**Updated:** 2026-12-17 (Stage 1 Unified Consolidation Complete)
**Parent Integration Workspace:** `/Users/nirmalapanchole/health-tribe-integrations` (`main` @ `adb67cfb24e495ab1632704712bc6be25b5a3dfb`)  
**Local Exclusion:** `/Users/nirmalapanchole/health-tribe-integrations/.git/info/exclude` (`canonical_repositories/`) — nested repositories are excluded from parent Git tracking without altering `.gitignore` or committing into parent history.  
**Operational Rule:** Stage 1 consolidation has been executed strictly on dedicated local integration branches inside `canonical_repositories/app` (`integrate/healthtribe-unified-stage1`) and `canonical_repositories/admin` (`integrate/healthtribe-admin-stage1`). Upstream canonical branches (`aws-production-migration`, `local_testing`, `local-testing`) and `canonical_repositories/backend` (`e0ccb613`) remain unmodified, and nothing has been pushed remotely.

---

## 1. Canonical Clones & Stage 1 Integration Summary

| Role | Repository Origin URL | Local Absolute Path | Baseline Branch & Commit | Stage 1 Integration Branch & HEAD | Working Tree |
|---|---|---|---|---|---|
| **Backend (Middleware)** *(READ-ONLY)* | `https://github.com/health-tribe/htt-flutter.git` | `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/backend` | `local-testing` @ `e0ccb6138f527ae1b7205e16407254b52532fd8e` (`2026-12-17 13:45:20 +0530`) | **READ-ONLY** (Unmodified) | Clean |
| **Web Admin** | `https://github.com/health-tribe/learn-hub.git` | `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin` | `local_testing` @ `3b9c131657c2fef2a3551d7cdbd9218131a3eaa9` (`2026-12-17 10:22:09 +0530`) | `integrate/healthtribe-admin-stage1` @ `6e75ea3` | Clean |
| **Flutter App** | `https://github.com/health-tribe/Health-Tribe-App.git` | `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app` | `aws-production-migration` @ `ecca6fa4dcc73c5e4a1f5f5e19dfc40cadbe2dcb` (`2026-12-17 13:31:03 +0530`) | `integrate/healthtribe-unified-stage1` @ `4e3db94` | Clean (generated `api_endpoints.dart` gitignored) |

---

## 2. Comparison Against Previous Canonical Audit Checkpoints

### A. Backend (`htt-flutter`, branch `local-testing`)
- **Prior Mac Audit Reference (`~/health-tribe-middleware-reference`):** `07817b3f14ae55ba731e7a1c8f42a157667495cd` (`2026-12-17 12:51:11 +0530`, `"shopify"`)
- **Canonical Review Snapshot (`~/health-tribe-canonical-review`):** `710b5404bde7ccf82e58f94c74d030b488002abb` (`2026-12-17 13:38:04 +0530`, `"shopify testing"`)
- **Current Central Clone (`canonical_repositories/backend`):** **`e0ccb6138f527ae1b7205e16407254b52532fd8e`** (`2026-12-17 13:45:20 +0530`, `"updated"`) — **2 commits ahead of `07817b3f`, 1 commit ahead of `710b5404`**.

#### Summary of Newer Upstream Backend Commits (`07817b3f..e0ccb613`)
1. **`710b5404` (`13:38:04 +0530`, `"shopify testing"`):**
   - Modified `memory.md`, `repositories/commerce_integration_m3.py`, `routers/commerce_shopify.py`, `tests/test_commerce_integration_m3_repository.py`, and `tests/test_commerce_integration_offline_acceptance.py` (`5` files, `+699 / -81`).
   - Hardened `resolve_webhook_secret_topology()` (`APP_SHARED_SECRET` + `PER_SHOP_SECRETS`), inventory/uninstall event verification, and added dev-store offline acceptance tests.
2. **`e0ccb613` (`13:45:20 +0530`, `"updated"`):**
   - Modified `routers/sessions.py` (`+29` lines, `@legacy_router.get("/config/features")` mounted under `/api` -> `GET /api/config/features`).
   - **Closes earlier gap `MW-05`:** Returns `features` JSON (`discover_trending_posts_enabled`, `discover_trending_posts_title`, `discover_series_programs_enabled`, `discover_products_enabled`) backed by env vars (`DISCOVER_*`, all booleans defaulting `False`).
- **Remaining Canonical Backend Gaps Still Observed at `e0ccb613`:**
  - `customer_support/` (`189` ops, `52` `support.*` tables) is **not** mounted yet (`0` `/api/v1/support/*` routes).
  - `connector/` package imported by `routers/commerce_shopify.py` (which is mounted at `main.py:542`) is **still absent** from `htt-flutter` (`NO_CONNECTOR_DIR`).
  - `services/wallet_service.py:19` still sets `DEFAULT_SILVER_PER_GOLD = 100`.
  - Note: Windows backend team is actively developing Shopify locally; treat `canonical_repositories/backend` strictly as a read-only reference.

### B. Web Admin (`learn-hub`, branch `local_testing`)
- **Prior Checkpoints (`~/health-tribe-canonical-review` & `~/health-tribe-admin-host` base):** `3b9c131657c2fef2a3551d7cdbd9218131a3eaa9` (`2026-12-17 10:22:09 +0530`, `"updated Challlene"`)
- **Central Clone Integration (`canonical_repositories/admin`):** Merged cleanly onto `integrate/healthtribe-admin-stage1` @ **`6e75ea3`** (`78/78` Vitest, `vite build`, `0` TS errors on `tsc --noEmit`).
- **Local Host Integration Delta (`~/health-tribe-admin-host`):** `integrate/customer-support-admin-host` is at `38dd05bf102b235f3440abf07684e7a37d9da749` (`2026-12-17 13:52:58 +0530`, `"fix(support-auth): enforce host authGeneration isolation, AbortController cancellation, and origin allowlist"`), ahead of `3b9c1316` with `/support-admin/*` and auth hardening.

### C. Flutter App (`Health-Tribe-App`, branch `aws-production-migration`)
- **Prior Canonical Review Snapshot (`~/health-tribe-canonical-review`):** `ecca6fa4dcc73c5e4a1f5f5e19dfc40cadbe2dcb` (`2026-12-17 13:31:03 +0530`, `"updated merge and testing"`)
- **Central Clone Integration (`canonical_repositories/app`):** Stage 1 unified consolidation + physical iPhone closure complete on `integrate/healthtribe-unified-stage1` @ **`4e3db94`** (`39b7f98` -> `587761d` -> `9a06792` -> `3be9e87` -> `8762554` -> `a8ec92d` -> `874f2e8` -> `e76d098` -> `c20277c` -> `1a4375a` -> `1a37ee2` -> `e0bd193` -> `4e3db94`), including epoch-fenced teardown, DST calendar midnight, ATS local networking, and KliK interactive circular thumb-scroll hover wheel (**Run / Trek / Ping**) above bottom nav bar.
- **Notable Baseline Context in `ecca6fa4`:** Already includes Discover Product Journey, Engagement V0.4.2, Care Intelligence, UCGE `1000:1` models, an earlier Customer Support snapshot, and new OSM `RunGeographicMap` files (`run_geographic_map.dart`, `run_map_config.dart`, `run_map_controller.dart`). Meanwhile `lib/core/constants/api_endpoints.dart` remains `.gitignore`d in upstream `aws-production-migration`.

---

## 3. Workspace Folder Structure

```text
/Users/nirmalapanchole/health-tribe-integrations/
├── .git/info/exclude                     # Excludes canonical_repositories/ locally
├── CANONICAL_WORKSPACE_REGISTRY.md       # This registry
├── PROJECT_MEMORY.md                     # Updated project memory
├── canonical_repositories/               # Independent read-only canonical clones
│   ├── backend/                          # htt-flutter (local-testing @ e0ccb613) [READ-ONLY]
│   ├── admin/                            # learn-hub (local_testing @ 3b9c1316)
│   └── app/                              # Health-Tribe-App (aws-production-migration @ ecca6fa4)
├── Health-Tribe-App-integration/         # Agent 1 active Flutter consolidation workspace
├── Health-Tribe-App-device-qa/           # Interactive QA server & iPhone UAT tools
├── customer_support/                     # Standalone Customer Support backend module
├── canonical_integration_kit/            # PG 17 52-table DDL, patches, CanonicalBackendBindings
├── shopify/                              # Standalone Shopify 2026-10 connector
├── web_admin_customer_support/           # Standalone Support Web Admin React plugin
└── (Sibling independent worktrees outside this folder)
│   ├── ~/health-tribe-admin-host         # integrate/customer-support-admin-host @ 38dd05bf
│   ├── ~/health-tribe-run-optimization   # Agent 2: feature/stage1a-run-optimization @ 2f882702b08e9487b7b6ca789848b435992a2cc8
│   ├── ~/health-tribe-klik-optimization  # Agent 3: feature/stage1b-klik-ai-optimization @ 1d08992db2815880bd83a426647a0a2cbfea9536
│   ├── ~/health-tribe-partner-demo       # demo/partner-iphone-ready @ 9971e4e (isolated fallback demo)
│   └── ~/health-tribe-discover-product-wt# feat/discover-product-journey @ 27e2a80
```

---

## 4. Repository Ownership & Merge Boundaries

| Repository / Workstream | Authoritative Owner | Merge Boundary & Protection Rules |
|---|---|---|
| `canonical_repositories/backend` (`htt-flutter`) | **Windows Backend Team** | **Strictly read-only on Mac.** Do not edit, migrate, or overwrite. Windows owns Customer Support mount, `connector/` packaging, `wallet_service.py` `1000:1` patch, Shopify M1–M4, Cognito/S3/Notifications, and PostgreSQL 17 DDL. |
| `canonical_repositories/admin` (`learn-hub`) | **Admin Host / Mac Consolidation (Agent 1)** | Consolidated on `integrate/healthtribe-admin-stage1` (`6e75ea3`, `/support-admin/*` + `authGeneration` session isolation) atop `local_testing` (`3b9c1316`). Upstream `local_testing` untouched. |
| `canonical_repositories/app` (`Health-Tribe-App`) | **Mac Consolidation (Agent 1) + Agent 2 (Run) + Agent 3 (KliK AI)** | Consolidated on `integrate/healthtribe-unified-stage1` (`874f2e8`): Agent 1 Customer Care `17/17` & Commerce, Agent 2 Stage 1A Run (`2f882702`, preserving `ecca6fa4` `RunGeographicMap`), Agent 3 Stage 1B KliK AI & Shared ML (`1d08992d` + 7 review fixes), Widget & Notification/Session security repairs, iOS Podfile.lock/pbxproj locked (`874f2e8`). Upstream `aws-production-migration` and sibling worktrees untouched. |
