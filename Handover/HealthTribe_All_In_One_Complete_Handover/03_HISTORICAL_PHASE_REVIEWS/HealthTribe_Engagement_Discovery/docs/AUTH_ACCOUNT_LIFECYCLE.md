# Authentication & Account Lifecycle

- **Auth Controller:** `AuthController` (`lib/features/auth/domain/auth_controller.dart`) manages sealed `AuthState` (`AuthUnknown`, `Unauthenticated`, `LockedBiometric`, `Authenticated`, `Refreshing`).
- **Token Storage:** `TokenVault.instance` (`lib/core/storage/token_vault.dart`) stores `ht.auth_bundle` (`access_token`, `refresh_token`, `user_id`, `expires_at`) in `SecureStore` (`FlutterSecureStorage`). `ht.device_id` and `ht.biometric_enabled` survive logout.
- **Session Restoration:** `AuthSwitchGate.initState` (`lib/features/auth/presentation/auth_switch_gate.dart`) triggers `AuthController.restoreSession()` (8s timeout). Checks `auth_login_expires_at` (30-day sliding window), refreshes if `tokens.isExpired` (`POST /api/auth/refresh`), and checks biometric lock.
- **Token Refresh:** Single-flight in `TokenVault.refreshTokens` with 30s cooldown on transient errors and `401` replay in both `AuthInterceptor` and `DioClient`.
- **Guest / Anonymous Users:** **Not supported.** `AuthSwitchGate` routes `Unauthenticated` directly to `PhoneLoginPage`, and `AccountLifecycleGate` (`lib/features/auth/presentation/account_lifecycle_gate.dart`) fails closed on `GET /api/v1/account/status` unless `accountStatus == 'active'`.
- **Account Switching & Logout Cleanup:** `AuthController.logout` / `forceLogout` increments `_sessionEpoch`, clears `TokenVault`, `DioClient` Hive `api_http_cache`, `NutritionLocalStore`, `NutritionChatLocalStore`, `OnboardingSnapshotStore`, `OfficialChallengesService`, `TribeRewardsService`, `HealthProvider`, `PushNotificationService.resetRegistrationCache()`, and calls `MealReminderService.instance.cancelAllLocalReminders()`.
- **Engagement Package Integration Hooks:**
  - Observe `authControllerProvider` for `Authenticated(userId)` (login / session restored / account change) and `Unauthenticated(reason)` (logout / session expired).
  - Canonical user ID: `AuthState.userId` / `TokenVault.read()?.userId`.
