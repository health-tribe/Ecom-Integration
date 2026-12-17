# All Relevant Paths (`integrate/healthtribe-unified-e2e`)

## Repositories & Workspaces
- Main Unified Repository & Branch: `/Users/nirmalapanchole/health-tribe-integrations` (`integrate/healthtribe-unified-e2e`)
- Isolated Product Journey Worktree (preserved reference): `/Users/nirmalapanchole/health-tribe-discover-product-wt` (`feat/discover-product-journey` @ `27e2a80`)
- Pre-consolidation Backup: `/Users/nirmalapanchole/health-tribe-integrations/backups/pre_unified_e2e_20261217T042900Z`

## Flutter Unified Application (`Health-Tribe-App-integration/`)
- Root manifest: `Health-Tribe-App-integration/pubspec.yaml`
- Environment & feature flags: `lib/core/config/env.dart`, `lib/core/config/feature_flags.dart`, `lib/core/providers/app_providers.dart`
- Discover & Product UI:
  - `lib/features/discover/presentation/screens/discover_page.dart`
  - `lib/features/commerce/presentation/commerce_routes.dart`
  - `lib/features/commerce/presentation/screens/shop_screen.dart`
  - `lib/features/commerce/presentation/screens/product_catalogue_hub_screen.dart`
  - `lib/features/commerce/presentation/screens/product_category_listing_screen.dart`
  - `lib/features/commerce/presentation/screens/curated_picks_screen.dart`
  - `lib/features/commerce/presentation/screens/product_screen.dart`
  - `lib/features/commerce/presentation/screens/cart_screen.dart`
  - `lib/features/commerce/presentation/screens/order_screens.dart`
  - `lib/features/commerce/presentation/widgets/product_discover_cards.dart`
  - `lib/features/commerce/presentation/widgets/product_discover_helpers.dart`
  - `lib/features/commerce/presentation/widgets/commerce_ui.dart`
- Commerce State & API:
  - `lib/features/commerce/providers/commerce_controller.dart`
  - `lib/features/commerce/providers/commerce_provider.dart`
  - `lib/features/commerce/data/repositories/commerce_repository.dart`
  - `lib/features/commerce/data/repositories/demo_commerce_repository.dart`
- Offers, Support, Care Intelligence & Engagement:
  - `lib/features/offers/data/models/offer_product_model.dart`
  - `lib/features/offers/data/repositories/offer_repository.dart`
  - `lib/features/customer_support/presentation/support_navigation.dart`
  - `lib/core/services/engagement/engagement_coordinator.dart`
  - `packages/healthtribe_care_intelligence/`
  - `packages/healthtribe_engagement/`
- iOS Configuration:
  - `ios/Runner/Info.plist`
  - `ios/OneSignalNotificationServiceExtension/NotificationService.swift`

## Backend, Connectors, Admin & QA Tools
- Unified Local QA Entry Point: `Health-Tribe-App-device-qa/qa_server/run_qa_backend.py`
- QA Commerce, Gold Coin, Shopify Simulator & Support Sync: `Health-Tribe-App-device-qa/qa_server/commerce_qa.py`
- QA Discover & Health API: `Health-Tribe-App-device-qa/qa_server/discover_health_qa.py`
- QA FORME Demo Seed: `Health-Tribe-App-device-qa/qa_server/seed_forme_demo.py`, `qa_forme_demo.json`
- Support Reference Server: `qa_tools/local_support_ref_server.py`
- Unified E2E Acceptance Runner: `qa_tools/run_unified_e2e_acceptance.py`
- Customer Support Core & Tests: `customer_support/`
- Shopify Connector & Tests: `shopify/`
- Web Admin Plugin: `web_admin_customer_support/`
- Canonical PG 17 Migration & Adapters: `canonical_integration_kit/`
