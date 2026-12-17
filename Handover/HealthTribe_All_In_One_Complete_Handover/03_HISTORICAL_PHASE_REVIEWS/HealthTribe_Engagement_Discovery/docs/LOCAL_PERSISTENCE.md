# Local Persistence & Offline Behaviour

- **SQLite (`AppDatabase` v4, `lib/core/database/app_database.dart`, `health_tribe.db`):**
  - `local_cache`, `sync_queue` (account-scoped `account_id`, quarantines legacy null rows), `garden_sessions`, `garden_session_thoughts`, `challenge_meal_completions`.
- **Hive (`HiveService`, `lib/core/services/hive_service.dart`):**
  - Boxes: `api_http_cache` (account-scoped `v2:acct:<sha256>`), `health_cache`, `running_v1` (`<accountId>:session:<runId>`), `discover_official_challenges_v1`, `official_challenge_overviews_cache`, `commerce_address_v1`, `discover_offer_v1`.
- **Secure Storage (`SecureStore` / `TokenVault`):** `ht.auth_bundle`, `ht.onboarding_snapshot_v1.<accountId>`, `ht.device_id`, `ht.biometric_enabled`.
- **SharedPreferences:** Feature flags, reminder preferences (`ht_reminder_preferences_<uid>`), pending notification/widget actions, run/meal local challenge states.
- **Safest Storage for Standalone Engagement Package:** Account-scoped SQLite tables in `AppDatabase` (or a dedicated `engagement.db` / `LocalCacheStore` namespace `engagement:<accountId>:...`) for engagement profile, activity timestamps, compact event history, cart recovery state, and notification registry, cleared/isolated by `accountId` on logout.
