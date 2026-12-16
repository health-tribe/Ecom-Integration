# Nutrition & Meal Tracking

- **Service & Store:** `NutritionService` (`lib/core/services/nutrition_service.dart`) + `NutritionLocalStore` (`lib/core/database/nutrition_local_store.dart`, SQLite `health_tribe.db`).
- **Critical Distinction — Scan vs Save/Persist:**
  - **Scan/Parse (NO persistence):** `POST /api/nutrition/scan-food` (`NutritionService.scanFood`, L1088) and `POST /api/nutrition/parse-voice` (`parseVoiceText`, L1210) only return `NutritionScanResult`. They do **not** write to the diary.
  - **Confirmed Persistence:**
    - Single entry: `POST /api/nutrition/diary` (`addDiaryEntry`, L845) or offline fallback to SQLite `sync_queue`.
    - Batch AI scan save: `NutritionService.saveMealBatch` (L908) executes an atomic SQLite transaction (`NutritionLocalStore.saveCompleteMeal`: updates `local_cache`, inserts `challenge_meal_completions`, enqueues `sync_queue` `create` rows) and calls `syncPendingDiaryOperations`.
    - Update / Delete: `PUT /api/nutrition/diary/{entryId}` (`updateDiaryEntry`, L962), `DELETE /api/nutrition/diary/{entryId}` (`deleteDiaryEntry`, L1020).
- **Meal Slots:** `NutritionMealType` (`breakfast`, `lunch`, `dinner`, `snacks`).
- **Diary & Summary:** `GET /api/nutrition/diary?date=YYYY-MM-DD`, `GET /api/nutrition/summary?date=YYYY-MM-DD`.
