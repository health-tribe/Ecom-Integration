# FLUTTER CONSOLIDATION & BUILD GUIDE

- **Branch / Commit:** `integrate/stage5-final-app` @ `bf5f4ce82624d201d587a95245ac263819978c92` (base `aws-production-migration` @ `ecca6fa4`).
- **Build Template & Secret Safety:** `lib/core/constants/api_endpoints.dart` is gitignored cleanly. Supply runtime flags via `--dart-define`:
  ```bash
  flutter build ios --profile --no-pub \
    --dart-define=FLAVOR=dev \
    --dart-define=API_BASE_URL=http://<MAC_LAN_IP>:8765 \
    --dart-define=ENABLE_DISCOVER_PRODUCTS=true
  ```
- **Why `--dart-define=FLAVOR=dev` is Required for QA Tests:** `Env.flavor` defaults to `'prod'`. Production builds forbid `DemoCommerceRepository(qaCatalogMode: QaCatalogMode.offlineFixtures)` (`QA_FIXTURES_FORBIDDEN`), so `customer_support_care_ml_integration_test.dart:1271` and `discover_product_journey_test.dart:1110` must run with `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=...`.
- **Top-Up Stage 5 Consolidation Fixes Applied (`bf5f4ce82624d201d587a95245ac263819978c92`):**
  1. Single-device push token lifecycle (`push_notification_service.dart`, `auth_controller.dart`): `POST /api/push/register` includes monotonic `client_event_ts`; logout invokes `DELETE /api/push/unregister?token=<token>` before clearing auth credentials.
  2. Program consultation type fix (`program_detail_screen.dart:1162`: `ApiResponse` non-generic).
  3. Async epoch safety (`stage4_runtime_binding_coordinator.dart`, `advanced_widget_orchestrator.dart`, `auth_session_cleanup_coordinator.dart`): await results stored in locals & re-checked with `_isCurrentSession(accountId, epoch)` before assigning state, publishing snapshots, or running commands; synchronous `beginTeardown()` resets `AdvancedWidgetOrchestrator`; `onAccountAuthenticated` compares both account and `targetGen`.
  4. Authoritative `WalletMembershipWidgetSummary.fromVerifiedState(...)` wired into `wallet_provider.dart` (`walletBalanceProvider`), `membership_provider.dart`, `tribe_rewards_service.dart`, and `stage4_runtime_binding_coordinator.dart`; `lifetimeEarnedInr` removed from widget shared storage.
  5. Privacy & Stage 3 config parity: `WidgetSharedSnapshotV3.computeAccountScopeDigest(accountId)` emits 16-hex SHA-256 matching backend `services/stage3_config_service.py`; `personalizationFeatureEnabled` separated from explicit opt-in `userPersonalizationConsent` (`personalization_consent == true`).
