# Health Tribe Consolidated Project Memory (`memory.md`)

See [PROJECT_MEMORY.md](file:///Users/nirmalapanchole/health-tribe-integrations/PROJECT_MEMORY.md) for the full release-candidate state, and [canonical_repositories/backend/memory.md](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/backend/memory.md) / [canonical_repositories/admin/memory.md](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/admin/memory.md) for repository logs.

## Quick Pointer Summary (2026-12-19 Final Top-Up Closure)
- **Active Branch (`integrate/unified-social-identity`, local only — zero remote pushes):** Local tag `rc/final-top-up-closure-20261219` across `backend` (`35d2c97`), `admin` (`9db7340`), and `app` (`e625bba`).
- **Backend (`canonical_repositories/backend` @ `35d2c97`):**
  - Added migration `20261219_01_club_payments_commerce_governance_closure.sql` (+ `_down.sql`), verified `UP -> DOWN -> UP` on scratch DB `healthtribe_m20261219_scratch` and applied on `healthtribe_phase6_final_integration_test`.
  - Implemented `services/club_payment_service.py`: blocked unverified client `payment_reference` paid activation (`403`); added server Razorpay purchase intents (`POST /api/club/memberships/purchase-intent`), HMAC/amount/currency/reuse verification (`/verify-payment`), renewal/upgrade handling, and webhook (`/api/webhooks/razorpay/club`) with refund revocation.
  - Connected Club redemptions strictly to real Commerce catalog/checkouts (`POST /api/club/redemption/quote`, catalog-bound `/reserve` with TTL expiry sweep, customer `CONFIRM`/`REVERSE` blocked `403`, automatic settle/cancel/partial-refund hooks inside `repositories/commerce_orders.py`).
  - Removed permissive `if not roles: return` RBAC fallback in `routers/club_config.py`; enforced strict draft isolation & Stage 3 Maker-Checker for Club offers, guides, and Recommendation taxonomy (`recommendation_taxonomy_snapshots`), lifted `limit=1000` / `limit=120` caps, and added `SKU > PRODUCT > CATEGORY` override precedence.
  - Verified **74 passed, 0 failed** in `17.40s` across 18 backend closure + P0 adversarial suites; OpenAPI **1,141** paths / **1,387** operations.
- **Web Admin (`canonical_repositories/admin` @ `9db7340`):**
  - Added Feature Discovery Guide Configurator + extended Tier/Offer fields in `ClubEcosystemPanel.tsx` / `club-ecosystem.ts` and Draft-Isolated Taxonomy Maker-Checker controls in `RecTaxonomyTagsPanel.tsx` / `recommendations-admin.ts`.
  - Verified `npx tsc --noEmit` (`0` errors), Vitest **18 files / 106 passed**, and `vite build` (`16.27s`).
- **Flutter App (`canonical_repositories/app` @ `e625bba`):**
  - Fixed clock determinism in `RunV2DetailScreen` (`goldens/run_v2/07_run_detail_v2.png` now passes); updated `ClubEcosystemService` & `ClubRedemptionStoreScreen` (server purchase intents, server quote, released coin holds only, stripped internal Figma codes `M01/R00`, no horizontal overflow on 393px); wired `klik_insight_page.dart` guide state to `/api/club/guide/state`.
  - Verified `flutter analyze` (`0` issues), **138 passed, 0 failed** across all 18 Flutter suites (`-j 1`), and `build/ios/iphoneos/Runner.app` (`--debug --no-codesign`).
- **Explicit Blockers:** Android SDK missing (`flutter doctor -v`); Figma MCP unavailable in this session; physical iPhone UAT pending founder approval; 20 Windows commerce offline tests expect DB name `healthtribe`; `test_buddy_ping_poke_e2e.py:317` has pre-existing UTC-vs-IST midnight variance.
- **Handover Archive:** `HealthTribe_Final_TopUp_Closure_Handover.zip` (+ `.sha256`).
