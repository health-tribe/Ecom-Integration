# Feature Flag & Rollback Specification (`FEATURE_FLAG_AND_ROLLBACK.md`)

## 1. Master Feature Flag State
- **Production Default:** **DISABLED** (`EngagementCoordinator._masterEnabled = false`, `_liveBackendVerified = false`).
- **Standalone Package Config (`packages/healthtribe_engagement/config/engagement_rules.json`):** `"enabled": false`, `"allowNeutralCartRecoveryWhenSupportUnavailable": true`, `"suppressCommerceOnUnknownSupport": true`, `"fatigueAdaptationEnabled": true`.
- **Verification of Disabled Behaviour:**
  - `EngagementCoordinator.recordDomainEvent`, `refreshSnapshots`, `observeCommerceState`, and `onAppLifecycleChanged` return early before allocating persistent writes or background work.
  - Confirmed in `e2e_regression_i8_i9_test.dart`: `coord.isMasterEnabled == false` yields `kv.data.isEmpty` and zero scheduled notifications.

## 2. Controlled Local Activation (I9 Verified)
- Only intended for designated local test accounts during QA:
  ```dart
  await EngagementCoordinator.instance.configureForLocalTesting(
    enabled: true,
    liveBackendVerified: false, // Set true only after local backend runtime verification
    allowNeutralCartRecovery: true,
    testAccountIds: {'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'},
  );
  ```
- Non-designated accounts (`accountB`) remain inactive (`isEnabledForAccount(accountB) == false`) even during local testing.

## 3. Rollback Verification & Procedure
1. **Immediate Runtime Rollback:** Invoke `await EngagementCoordinator.instance.restoreProductionDefaults();`:
   - Sets `_masterEnabled = false`, `_liveBackendVerified = false`, clears `_localTestAccounts`.
   - Reconciles & cancels all engagement-owned notifications (`[900000..999000]`) for the active account.
   - Leaves `MealReminderService` (`[0..20000]`, `999999`) and `ChallengeReminderService` (`[800000..899999]`) completely untouched.
2. **Code-Level Rollback:** Revert `feat/engagement-v042-integration` or remove `EngagementCoordinator` / `EngagementHooks` calls and delete `lib/core/services/engagement/` + `packages/healthtribe_engagement/`. No database migrations or backend changes exist to undo.
3. **Final State Confirmed:** Master flag is currently **disabled (`false`)**.
