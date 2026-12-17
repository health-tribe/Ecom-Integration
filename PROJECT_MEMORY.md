# PROJECT MEMORY — HEALTH TRIBE UNIFIED WORKSPACE (`~/health-tribe-integrations`)

**Updated:** 2026-12-17  
**Branch / Commit:** `integrate/healthtribe-unified-e2e` (`HEAD` `fb6fbc5d93ed362bdc1921b00b625351bf94bda2`; prior hardened `48a3afb9633b5d0d048f0ac8c12d8033d0d47bad`)  
**Safe Pre-Edit Backup:** `backups/pre_combined_host_admin_20261217/`

## Workspace Topology & Truth Rules
1. **Active Flutter Unified Host App:** `Health-Tribe-App-integration/` (includes Discover Product Journey, Care Intelligence, Engagement, Commerce, Rewards, Challenges, and all 17 connected Customer Care entry points).
2. **Local QA Server & Interactive Device State:** `Health-Tribe-App-device-qa/qa_server/run_qa_backend.py` on `0.0.0.0:8765` (current Mac LAN IP `en0`: `172.20.10.2`). Automated tests must **never** alter `qa_commerce_state.json`, `qa_health_state.json`, `qa_device_uat.db`, or `qa_forme_demo.json` (verify via SHA-256).
3. **Web Admin Plugin (`web_admin_customer_support/`):** Canonical Web Admin host portal repository does **not** exist on this Mac. Maintain strict barrel isolation (`src/index.ts` excludes `DevPreviewHarness`) and deliver portable integration patches instead of building a replacement portal.
4. **Canonical Windows Backend Ownership:** `canonical_integration_kit/` carries DDL + adapter container + `1 Gold = 1,000 Silver = INR 1` wallet currency patches; PostgreSQL repositories, Cognito auth, S3 KMS, Notifications, live Razorpay/Shopify, and `PAYMENT`/`WALLET`/`CHALLENGE` ownership bridges stay owned by Windows backend (`CANONICAL_BACKEND_DEPENDENCIES.md`).
5. **Pre-Existing Unrelated Failures Preserved Untouched:** `Health-Tribe-App-integration/test/challenges_integration_regression_test.dart` (documented prior challenge test bug) and `Health-Tribe-App-integration/test/discover_challenges_cache_test.dart` (`DiscoverPage renders Shimmer skeleton cards during cold load` pre-existing `Pending timers` from `CommerceController.initialize` in `FakeAsync`) were not masked or altered.
6. **Physical iPhone UAT Boundary:** Automated tests never stand in for founder hardware UAT (`UAT-DEVICE-01`, `UAT-DEVICE-02` stay `PENDING_FOUNDER_UAT` until verified on `Admin’s iPhone`).
