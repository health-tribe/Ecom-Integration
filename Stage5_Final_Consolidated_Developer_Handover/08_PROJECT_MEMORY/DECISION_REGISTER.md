# STAGE 5 ARCHITECTURE & PRODUCT DECISION REGISTER

1. **KliK / YAP Naming & Circular Thumb-Scroll Dock:** Default KliK landing = Insights; bottom-right 360° circular rotary dock holds Run, Trek (`Coming Soon`), and Ping (`Local Preview`) without redundant top Nutrition/Fitness/Vitals pills (`4e3db94`).
2. **Wallet Currency Invariant:** Locked `1 Gold = 1,000 Silver = INR 1` across Flutter models/services/UI and backend `DEFAULT_SILVER_PER_GOLD = 1000` (`e3af7e2`), preserving historical `100:1`/`10:1` ledger views without mutation.
3. **Production Safety Flags Kept Off:** `advancedWidgetsEnabled`, `liveActivitiesEnabled`, `orderDeliveryLiveActivityEnabled`, `officialRunningRewardsEnabled`, `livePushEnabled`, `liveSmsEnabled`, paid/Gold plans all default `false`.
4. **Non-PII Shared Widget Scope:** Raw user IDs never enter App Group `UserDefaults` / Android `SharedPreferences`; only deterministic 16-hex SHA-256 `accountScopeDigest` is written (`bf5f4ce`).
5. **QA Catalog Production Guard Preserved:** `DemoCommerceRepository` rejects offline fixtures in `Env.isProd` (`QA_FIXTURES_FORBIDDEN`); Flutter QA tests run with explicit `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=...`.
