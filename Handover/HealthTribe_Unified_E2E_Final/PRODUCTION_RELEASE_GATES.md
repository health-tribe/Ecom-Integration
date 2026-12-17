# Production Release Gates

Do not remove or relax any gate below without founder/engineering sign-off:

1. **Commerce QA Fixtures Strictly Disabled in Prod**
   - `Env.isProd` (`FLAVOR=prod`) enforces `QaCatalogMode.liveLocalBackend` and throws `QA_FIXTURES_FORBIDDEN` if `offlineFixtures` is invoked.
   - `Env.validateApiBaseUrl` requires public HTTPS (`api.healthtribe.co.in`) in `prod` builds.
2. **Customer Care Intelligence Master Gate (`masterEnabled: false`)**
   - `careIntelligenceFeatureFlagsProvider` defaults to `CareIntelligenceFeatureFlags.productionDisabled` unless `!Env.isProd && ENABLE_CARE_INTELLIGENCE=true`.
   - Shared ML (`sharedMlServiceProvider` for Nutrition/Meal/Voice/Docs) remains decoupled from Care Intelligence master switch.
3. **Engagement Master Switch (`_masterEnabled = false`)**
   - `EngagementCoordinator.instance` ships disabled by default and requires explicit remote/host activation plus non-empty live support suppression check (`UNRESOLVED_COMPLAINT` fails closed).
4. **Discover Products Flag (`ENABLE_DISCOVER_PRODUCTS`)**
   - Production visibility of the Discover `Products` tab is controlled remotely via `/api/config/features` (`discover_products_enabled`). Compile-time override (`ENABLE_DISCOVER_PRODUCTS=true`) is permitted only when `!Env.isProd`.
5. **Payment & Shopify Adapter Isolation**
   - No Razorpay test keys or QA payment-simulator endpoints (`initiate-payment`, `verify-payment` bypass, `/api/commerce/admin/orders/*/simulate-fulfilment`) may be mounted in production.
   - Production Shopify connector must mount `canonical_integration_kit/adapters/` against PostgreSQL with KMS-managed OAuth/HMAC secrets.
