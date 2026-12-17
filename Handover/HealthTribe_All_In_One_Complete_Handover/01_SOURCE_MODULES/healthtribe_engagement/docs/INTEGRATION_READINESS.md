# Integration Readiness — V0.4.2 (Frozen Standalone)

## Standalone Readiness Verdict

**Status: FROZEN STANDALONE CANDIDATE — READY FOR HOST INTEGRATION & PHYSICAL DEVICE/BACKEND VALIDATION**

All standalone V0.4.2 hardening goals, `ENG-01` through `ENG-08` review corrections, host configuration policy (`allowNeutralCartRecoveryWhenSupportUnavailable: true` in `config/engagement_rules.json`), and mandatory interaction-time revalidation for commerce and eligibility-dependent reward interventions (`dispatchNotification` fail-closed with no cached fallback) are implemented and verified (`85/85` passing).

## Outstanding Integration Requirements

- **Native Mobile Notification Verification:** Physical Android and iOS testing (permissions, `zonedSchedule`, cold-start tap routing, shared plugin capacity) was not executed in this environment (`macOS`/`Chrome` only).
- **Authenticated Backend Verification:** Live authenticated payload verification against the 8 `HealthTribeReadApi` endpoints remains required during host integration.

## What Is Verified Standalone

- **Zero analyzer issues** across core (`healthtribe_engagement`), bridge (`healthtribe_engagement_flutter`), and example (`engagement_test_app`).
- **Crash-safe notification registry (`ht_engagement_notification_registry_v3`)**: two-phase `allocating -> scheduled` and `cancelling -> released` persistence, orphan sweep inside `[900000..999999]`, retry without duplicate IDs, and `ExternalNotificationInventory` interface ready to wrap `MealReminderService` and `ChallengeReminderService` without modifying them.
- **Commerce safety**: never initiates payments or creates orders; payment success without confirmed `order_id` stays `unknown` and suppresses promotional recovery; unknown support status suppression configurable (`suppressCommerceOnUnknownSupport = true` by default).
- **Comeback & historical import**: 2/4/7/14/30-day app & health thresholds, mutual exclusion, app/health return detection, welcome-back intervention, first confirmed activity after inactivity, 3-day consistency reinforcement, and verified historical import (`occurredAt` separated from `syncedAt`, never resetting active inactivity).
- **Fatigue & attribution**: local response adaptation via observable signals only; 1:1 deduplicated observational attribution across carts, checkouts, orders, app/health reactivation, challenges, and rewards.

## Strict UI Preservation & Headless Contract

- **Headless Business Logic Only:** `healthtribe_engagement` (`lib/`) and `healthtribe_engagement_flutter` (`flutter_bridge/`) contain zero UI pages, screens, widgets, banners, dialogs, bottom sheets, or visual components.
- **No Production UI Changes:** All engagement interventions must use existing Health Tribe notification infrastructure and navigate exclusively to existing Health Tribe screens via verified `HealthTribeNavigationAdapter` (`HostDestination`) contracts.
- **Unavailable Destinations:** Use `EngagementConfig.unavailableRoutes` / `routeFallbacks` and `HealthTribeNavigationAdapter.unavailableDestinations` / `fallbackDestinations` to disable an intervention or route to an approved existing fallback screen—never create replacement screens.
- **Example App Scope:** `example/` is strictly a developer-only testing harness and must **never** be integrated into the production Flutter application.
- **UI Governance:** Any future visible UI change requires explicit approval from Nirmala; preserve original Flutter and Figma designs completely.

## Remaining Host Integration Prerequisites

1. **Device/Simulator Native Validation:** Execute [NATIVE_NOTIFICATION_TEST_PLAN.md](NATIVE_NOTIFICATION_TEST_PLAN.md) on physical Android and iOS builds.
2. **External Inventory Adapter:** Implement `ExternalNotificationInventory` in the host reading active IDs from `MealReminderService` (`0..12314`) and `ChallengeReminderService` (`800000..899999`), sharing the same `FlutterLocalNotificationsPlugin` singleton.
3. **Authenticated Transport & Revalidation:** Wire `HealthTribeReadApi` (`ReadTransport`) and `HealthTribeNavigationAdapter` (`ActionPort`) with host auth checks, account verification, and fresh cart/checkout/order revalidation before navigation.
4. **Support Policy Decision:** Confirm whether `suppressCommerceOnUnknownSupport` stays `true` until backend exposes order-linked support status, or wire an authoritative support snapshot.
5. **Startup & Auth Lifecycle Hooks:**
   - Call `EngagementService.activate(accountId)` on login/cold start (automatically runs startup `reconcile()`).
   - Call `EngagementService.logout()` on logout (cancels account-scoped notifications).
   - Inject `TimezoneCalendarPolicy` from `healthtribe_engagement_flutter` initialized with the device's local IANA timezone.
   - Keep `EngagementConfig.enabled = false` behind a controlled host feature flag until staged rollout.
