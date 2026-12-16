# Steps & Physical Activity

- **Health Platforms:** `health: ^13.3.1` (Apple HealthKit & Android Health Connect) and `pedometer: ^4.2.0` wrapped by `HealthSyncService.instance` (`lib/core/services/health_sync_service.dart`).
- **Step Sync to UCGE (`ActivityStepsService.instance`, `lib/core/services/activity_steps_service.dart`):**
  - `POST /api/v1/activity/steps/sync`: `{ date (YYYY-MM-DD), steps (0..200000), source (HEALTH_CONNECT|APPLE_HEALTHKIT), timezone (default Asia/Kolkata), recorded_at (tz-aware ISO8601) }`.
  - **Success Confirmation:** `statusCode == 200 && result.success == true` (`StepSyncResult`), then triggers `OfficialChallengesService.instance.refreshActiveProgresses()`.
  - `GET /api/v1/activity/steps/today?timezone=...` -> `DailyStepSnapshot`.
  - `GET /api/v1/activity/steps/history?start_date=...&end_date=...` -> `StepHistoryResult`.
- **Health Hub Sync (`HealthSyncService.syncDailySummaryToBackend`):**
  - Primary: `POST /api/health/sync-hub` with `HealthDailySummary.toJson()`.
  - Fallback: `POST /api/health/vitals` (5-minute duplicate step suppression).
- **Local Caching:** `HealthProvider` (`lib/core/services/health_provider.dart`) caches in Hive box `health_cache` (`health_data_payload_<uid>`, `vitals_fast_cache_<uid>`, 24h TTL).
- **Historical vs Today:** `fetchTodaySummary()` queries `[localMidnight, now]`; `getStepHistory` queries date range `[start_date, end_date]`.
