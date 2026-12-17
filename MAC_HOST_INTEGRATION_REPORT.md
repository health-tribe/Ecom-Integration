# MAC HOST INTEGRATION REPORT — FINAL CONSOLIDATION

**Date:** 2026-12-17  
**Mac Consolidation Workspace:** `/Users/nirmalapanchole/health-tribe-integrations` (`integrate/healthtribe-unified-e2e` / `main`)  
**Actual Admin Host Workspace:** `/Users/nirmalapanchole/health-tribe-admin-host` (`integrate/customer-support-admin-host`, branched from `https://github.com/health-tribe/learn-hub.git` `local_testing` `3b9c131657c2fef2a3551d7cdbd9218131a3eaa9`)  
**Canonical Middleware Reference (READ-ONLY):** `/Users/nirmalapanchole/health-tribe-middleware-reference` (`https://github.com/health-tribe/htt-flutter.git` `local-testing` `07817b3f14ae55ba731e7a1c8f42a157667495cd`)  
**Safe Pre-Edit Backup:** `backups/pre_combined_host_admin_20261217/`

---

## 1. Executive Summary

1. **Flutter Customer Care Host Integration (`Health-Tribe-App-integration/`):**
   - Verified all **17/17** `SupportEntrySurface` contracts wired cleanly via `CustomerSupportNavigator` and the shared `CustomerCarePage` + Care Intelligence + `EngagementCoordinator` stack.
   - Closed **Order Selection** gap in `OrderHistoryScreen`: never silently binds the latest order when `>= 2` orders exist; presents an explicit `Select an order for support` modal sheet (handling 0 orders, 1 order, multiple orders, and multi-line / multi-partner line selection via `Select item in #...`, with distinct barrier-dismiss vs explicit `General or unlisted order help`).
   - Closed **Running vs Challenge Context** gap in `RunChallengePage` & `CustomerSupportNavigator.openFromRunningChallenge`: general running sessions pass `entityType: 'GENERAL'` + `metadata['run_session_id']` without fabricating `challenge_id`, whereas challenge-qualified runs (`_joined != null`) pass authoritative `challenge_id` alongside `run_session_id` (preserving UCGE ownership).
   - Updated `commerce_models.dart` so `partnerId` parses `row['partner_id'] ?? row['seller_id']` safely for canonical `htt-flutter` payloads without fabricating partner metadata, and issued non-interfering coordination contract `patches/RUN_AGENT_SUPPORT_CONTRACT.md` for the parallel Run Optimization agent (`~/health-tribe-run-optimization`).
   - Built real integrated iOS dev target (`flutter build ios --debug --no-codesign` -> `build/ios/iphoneos/Runner.app`) pointed at Mac LAN `http://172.20.10.2:8765`.
2. **Actual Web Admin Host Integration (`~/health-tribe-admin-host`, `learn-hub`):**
   - Mounted `CustomerSupportAdminPlugin` (`@healthtribe/customer-support-web-admin`) inside the authenticated `<SupportAdminRoute><AppLayout>` shell under `/support-admin/*` (`/support-admin/dashboard`, `/tickets`, `/partners`, `/finance`, `/callbacks`, `/configuration`, `/reports`, `/downloads`).
   - Hardened `src/lib/auth-session.ts`, `src/lib/api-client.ts`, `src/contexts/AuthContext.tsx`, and `SupportAdminClient` with `sessionEpoch` tracking, host-wide `refreshAccessTokenSingleFlight()`, single retry max on expired `HTTP 401`, logout/identity-switch cancellation, and Bearer-protected export downloads (`downloadExportBlob`). Zero `DevPreviewHarness` or QA tokens in production routes.
   - See [WEB_ADMIN_HOST_INTEGRATION_REPORT.md](file:///Users/nirmalapanchole/health-tribe-integrations/WEB_ADMIN_HOST_INTEGRATION_REPORT.md) and [ADMIN_HOST_AUTHENTICATION_REPORT.md](file:///Users/nirmalapanchole/health-tribe-integrations/ADMIN_HOST_AUTHENTICATION_REPORT.md).
3. **Read-Only Middleware API Reconciliation (`~/health-tribe-middleware-reference`, `htt-flutter`):**
   - Audited `main.py` (`64` routers, `938` AST routes) vs `openapi.json` (`266` paths) vs `UPDATED_API_CONTRACT_REGISTRY.json` (`260` QA routes) vs `learn-hub` & Flutter callers without editing canonical middleware or running canonical DB migrations.
   - See [MIDDLEWARE_API_RECONCILIATION.csv](file:///Users/nirmalapanchole/health-tribe-integrations/MIDDLEWARE_API_RECONCILIATION.csv) and [BACKEND_CONTRACT_MISMATCHES.md](file:///Users/nirmalapanchole/health-tribe-integrations/BACKEND_CONTRACT_MISMATCHES.md).

---

## 2. Parallel Agent & Sibling Worktree Coordination

| Worktree Path | Branch / Commit | Ownership & Action Taken |
|---|---|---|
| `/Users/nirmalapanchole/health-tribe-run-optimization` | `feature/stage1a-run-optimization` (`7276cfd`, 14 dirty files) | **Left strictly untouched.** Documented non-conflicting Support entrypoint hook in `patches/RUN_AGENT_SUPPORT_CONTRACT.md` for `run_challenge_page.dart` / `run_tracking_page.dart`. |
| `/Users/nirmalapanchole/health-tribe-discover-product-wt` | `feat/discover-product-journey` (`27e2a80`) | **Left strictly untouched.** Preserved Discover -> Product -> Shopper flow with zero unsolicited support tickets. |

---

## 3. Flutter Host Gap Closures & Exact Files Changed

| File | Exact Change | Classification |
|---|---|---|
| `Health-Tribe-App-integration/lib/features/commerce/data/models/commerce_models.dart` | Added `Product.partnerId`, `OrderSummary.partnerId`/`partnerIds`/`isMultiPartner`/`paymentId`, `OrderLine.productId`/`skuId`/`skuCode`/`brandId`/`brandName`/`partnerId`; accept `(row['partner_id'] ?? row['seller_id'])` safely for canonical `htt-flutter` payloads. | `IMPLEMENTED_AND_VERIFIED` |
| `Health-Tribe-App-integration/lib/features/commerce/presentation/screens/order_screens.dart` | Connected Checkout, Payment failure, OrderDetail, and OrderHistory support flows; replaced silent `_items.firstOrNull` selection in `OrderHistoryScreen` with `_openOrderHistorySupport` (0 / 1 / explicit modal order picker + multi-line/multi-partner item picker via `_buildOrderSupportContext`). | `IMPLEMENTED_AND_VERIFIED` |
| `Health-Tribe-App-integration/lib/features/customer_support/data/api_care_repository.dart` | Serialized present, non-empty authoritative identifiers (`order_id`, `order_line_id`, `product_id`, `sku_id`, `payment_id`, `checkout_session_id`, `challenge_id`, `run_session_id`, `ticket_id`, `brand_id`, `brand_name`, `partner_id`, `return_id`) into `metadata['context_attribution']` without fabrication. | `IMPLEMENTED_AND_VERIFIED` |
| `Health-Tribe-App-integration/lib/features/customer_support/presentation/support_navigation.dart` | Wired all `17/17` `SupportEntrySurface` contracts; added `runSessionId` option on `openFromRunningChallenge` (attaches `challenge_id` ONLY when qualified Challenge exists). | `IMPLEMENTED_AND_VERIFIED` |
| `Health-Tribe-App-integration/lib/features/challenges/presentation/screens/run_challenge_page.dart` | Passed `challengeId: _joined?.challengeId` (`null` on general runs) and `runSessionId: _tracker.activeSessionId` so general Run sessions never fabricate `challenge_id`. | `IMPLEMENTED_AND_VERIFIED` |
| `Health-Tribe-App-integration/lib/features/customer_support/providers/customer_support_providers.dart` | Added dev LAN `approvedLocalOrigins` trust in `HostCareSignedUploader`. | `IMPLEMENTED_AND_VERIFIED` |
| `Health-Tribe-App-integration/lib/features/customer_support/presentation/customer_care_page.dart` | Handled initial `CareScreen.safety`, `human`, `callbackForm`, `orderHelp`, and `categories` navigation. | `IMPLEMENTED_AND_VERIFIED` |
| `Health-Tribe-App-integration/lib/features/commerce/presentation/screens/product_screen.dart`, `return_screen.dart` | Connected `productDetails` (normal + urgent safety/damage) and `returnRequest` entrypoints with SKU/brand/partner attribution. | `IMPLEMENTED_AND_VERIFIED` |
| `Health-Tribe-App-integration/lib/features/rewards/*`, `challenges/*`, `nutrition/*`, `health_vitals/*`, `settings/account/*`, `shared/widgets/api_error_state.dart` | Connected wallet, rewards, challenge, step tracking, nutrition, health sync, profile/account, and dual `Report`/`Get Support` error fallback while preserving `IssueReportingPage`. | `IMPLEMENTED_AND_VERIFIED` |
| `Health-Tribe-App-integration/test/customer_support_host_integration_test.dart` | Added comprehensive host tests for all 17 contracts, OrderHistory 0/1/multi-order & multi-partner line picker, and General vs Qualified Run separation. | `IMPLEMENTED_AND_VERIFIED` |
| `Health-Tribe-App-device-qa/qa_server/commerce_qa.py` | Local-QA-only support ref attribution sync for `WALLET`, pending/failed `PAYMENT`, and QA `CHALLENGE` IDs (`interactive QA state untouched`). | `LOCAL_QA_VERIFIED` |

See [FLUTTER_SUPPORT_ENTRY_POINT_MATRIX.csv](file:///Users/nirmalapanchole/health-tribe-integrations/FLUTTER_SUPPORT_ENTRY_POINT_MATRIX.csv) and [E2E_SCENARIO_TRACEABILITY.csv](file:///Users/nirmalapanchole/health-tribe-integrations/E2E_SCENARIO_TRACEABILITY.csv).
