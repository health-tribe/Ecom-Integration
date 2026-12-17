# CANONICAL BACKEND OWNERSHIP HANDOFF

**Status:** **`BACKEND_WRITE_OWNERSHIP_RELEASED`**  
**Timestamp:** 2026-12-17T20:20:00+05:30  
**Releasing Agent:** Mac Host / Flutter / QA / Admin Closure Agent

---

## 1. Repository State & Git Checkpoints

- **Actual Repository Path:** `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/backend`
- **Current Branch:** `integrate/canonical-full-stack-closure`
- **Current HEAD Commit:** `4185520d35f8d259a369d310f7f3d9469daf1bac` (`merge: combine Stage 5 backend (e3af7e2) with origin/local-testing (612d7dc)`)
- **Backup Tag Created Prior to Merge:** `backup/pre-full-stack-closure-20261217` -> `e3af7e2b709adaacbd90df7d0d2fb7d5d4cd2b4e` (`integrate/stage5-final-backend`)
- **Upstream Reconciliation (`origin/local-testing`):**
  - Fetched `origin/local-testing` @ `612d7dc1deb05fcbbca5a72bc19520b6f41e1932` (`shopify complete testing done`, atop `d2c62bde5703a863a6fc95dfb0ab37712a155329` vendoring `healthtribe_shopify_connector-0.1.0-py3-none-any.whl`).
  - Cleanly merged `origin/local-testing` (`612d7dc`) atop `integrate/stage5-final-backend` (`e3af7e2`) into `integrate/canonical-full-stack-closure` (`4185520`), preserving all Shopify M1–M4 + `routers/support.py` + `routers/challenges_v1.py` + Stage 3 Dynamic Config (`567b4a3`) + Wallet `1000:1` (`e3af7e2`). `main.py` auto-merged cleanly.
- **Working Tree Status:** **Clean** (`0` dirty files, `0` source code edits made by this agent, `0` partial migrations).
- **Source Patches Already Applied in `4185520`:** Only the clean upstream merge commit `4185520` combining `e3af7e2` and `612d7dc`. No local functional patches were written to `canonical_repositories/backend`.

---

## 2. Database, Migrations & Observed Backend Test Result

- **PostgreSQL Engine Running:** PostgreSQL 17.11 (`/tmp:5432`, databases: `healthtribe_test`, `ht_story_media_test_p0`, `postgres`).
- **`healthtribe_test` Existing Tables (`21` relations):** `account_lifecycle`, `ap_notifications`, `ap_push_tokens`, `challenges`, `notifications`, `nutrition_personalization_preferences`, `nutrition_saved_meals`, `platform_settings`, `profiles`, `reminder_preferences`, `running_sessions`, `stage3_admin_role_assignments`, `stage3_ai_prompt_test_cases`, `stage3_ai_prompt_versions`, `stage3_config_audit_log`, `stage3_config_policies`, `stage3_notification_campaigns`, `stage3_notification_delivery_events`, `stage3_widget_configs`, `user_identity_links`, `user_roles`.
- **Observed Test Run Result (`tests/test_stage3_dynamic_configuration.py`):**
  - Command: `PYTHONPATH=".:../..:../../shopify" DATABASE_URL="postgresql://nirmalapanchole@localhost:5432/healthtribe_test" DIRECT_URL="postgresql://nirmalapanchole@localhost:5432/healthtribe_test" /Users/nirmalapanchole/health-tribe-stage3-backend/.venv/bin/pytest -q tests/test_stage3_dynamic_configuration.py`
  - **Outcome:** Failed during collection (`psycopg2.errors.UndefinedTable: relation "event_outbox" does not exist`) because `612d7dc` added `main.py:567` calling `mount_support_integration(app)` at module import time against `DATABASE_URL` (`healthtribe_test`), and `healthtribe_test` does not yet have the Customer Support PostgreSQL tables (`canonical_integration_kit/` migrations) applied, nor core schema tables like `nutrition_diary` / `user_vitals`.
  - **Python Venv Location:** `/Users/nirmalapanchole/health-tribe-stage3-backend/.venv/bin/python` (note: use `PYTHONPATH="."`, NOT `core/`, because `core/redis.py` shadows top-level `redis` package if `core` is on `sys.path`; also include `/Users/nirmalapanchole/health-tribe-integrations` and `/Users/nirmalapanchole/health-tribe-integrations/shopify` or install `vendor/healthtribe_shopify_connector-0.1.0-py3-none-any.whl`).
- **Completed vs. Incomplete Backend Closure Work:**
  - **Completed:** Branch creation (`integrate/canonical-full-stack-closure` @ `4185520`) reconciling `integrate/stage5-final-backend` (`e3af7e2`) with `origin/local-testing` (`612d7dc`).
  - **Incomplete (Owned by Canonical Backend Agent):** All PostgreSQL additive migrations (+ rollback scripts) and canonical router/service parity items below remain **to be implemented**.

---

## 3. Required Canonical API Contracts & Flutter Dependencies

Flutter & local QA currently enforce and expect the following contracts (documented alongside QA reference behavior in `Health-Tribe-App-device-qa/qa_server/unified_qa_extensions.py` and `discover_health_qa.py`):

1. **Nutrition Diary Idempotency (`routers/nutrition.py`, `POST /api/nutrition/diary`):**
   - Accept optional `client_entry_id` on `DiaryEntryCreate` + unique partial index `(user_id, client_entry_id)` on `public.nutrition_diary` so double-taps/sync retries return the existing entry cleanly without duplicating calorie/macro totals.
2. **Saved Meals Parity (`routers/stage3_config.py` / `nutrition_saved_meals`):**
   - Already partially implemented via `nutrition_stage3_router` (`/api/nutrition/saved-meals`) and `nutrition_saved_meals` table (`20261217_01_stage3_dynamic_configuration.sql`). Verify Flutter `SavedMealsService` payload fields match `SavedMealCreate` / `SavedMealUpdate` cleanly (including `meal_id`/`id`, `items`, `default_meal_type`, `submission_id`, zero duplicate diary rows).
3. **7-Day Meal Plans & Grocery Lists Persistence (`routers/nutrition.py` + PostgreSQL additive migration):**
   - `GET /api/nutrition/meal-plans` -> `{"items": [...]}`
   - `POST /api/nutrition/meal-plans` -> stores/upserts account-scoped plan (`plan_id`, `version`, `title`, `target_daily_calories`, `is_confirmed`, `is_cancelled`, `days_json`, `updated_at`) with version conflict safety (reject stale overwrites with `409` or return reconciled latest). Saving a plan must **never** write diary rows or challenge rewards.
   - `GET /api/nutrition/grocery-lists` (supports optional `?plan_id=...&plan_version=...`) -> `{"items": [...]}`
   - `POST /api/nutrition/grocery-lists` -> persists consolidated grocery list strictly bound to `(user_id, plan_id, plan_version)` + `categories_json` + `confirmed` vs `estimated` item flags.
4. **AI Food Prompt & Honest Error Handling (`routers/nutrition.py`, `model="gemini-flash-latest"`):**
   - Retain `gemini-flash-latest`.
   - Update `SCAN_FOOD_PROMPT` and `/parse-voice` prompt to preserve `"English, Hindi, and Hinglish (including Devanagari)"`, explicit **anti-substitution** (`Besan ki Roti` != `Whole wheat roti`, `Gavar Sabji` != `Mixed vegetable sabji`) and **anti-omission** (`Dahi`, accompaniments) rules, and accept `previous_items` / `conversation_id` on `/parse-voice`.
   - **Critical Bug at `routers/nutrition.py:1387–1389`:** Currently catches `Exception` on `parse_voice` and logs without raising, causing FastAPI to return `null`! Raise HTTP `503`/`500` cleanly so live AI failure never silently passes or swaps to synthetic output.
   - Preserve conversation history and image context on `/chat`, `/chat/image`, `/inference/{id}/rerun`.
5. **Health Sync Hub & Synced Provenance Immutability (`routers/health.py`, `repositories/vitals.py`, PostgreSQL additive migration):**
   - Add additive columns to `public.user_vitals` (or companion provenance table + rollback SQL): `source_name`, `source_id`, `device_model`, `recording_method` (`automatic`, `manual`, `active`, `unknown`), `is_manual` (boolean), `source_apps` (jsonb), `contributions_by_metric` (jsonb), `sleep_stages` (jsonb), `sleep_session_count` (int), `day_key` (date/text).
   - Add `POST /api/health/sync-hub` accepting normalized `HealthDailySummary` (`steps`, `has_steps`, `active_calories`, `has_active_calories`, `active_minutes`, `has_active_minutes`, `distance_meters`, `has_distance`, `avg_heart_rate`, `resting_heart_rate`, `hrv_sdnn_ms`, `sleep_minutes`, `sleep_stages`, `sleep_session_count`, `source_apps`, `contributions_by_metric`, `is_manual`, `day_key`).
   - Preserve meaningful zero measurements when `has_*` is true (do not drop `0` steps / `0.0` active calories / `0` distance / `0` sleep if explicitly flagged recorded).
   - Never collapse multi-source aggregates into `source_apps[0]` — preserve full `source_apps` and `contributions_by_metric`.
   - Distinguish manually entered Apple Health / Health Connect samples (`recording_method == 'manual'` / `is_manual == True`) from automatic external records.
   - Enforce **HTTP `403`** on `POST /api/health/vitals` (manual overwrite of externally synced metric) and `DELETE /api/health/vitals/{vital_id}` when the target record is externally synchronized (`not is_manual` and `source` in `apple_health`, `health_connect`, `garmin`, `strava`, `gps`, etc.).
6. **UCGE Verified Source Integrity (`services/activity_adapters.py`, `routers/challenges_v1.py`):**
   - Ensure `USER_VITAL` `source_filter` excludes `'manual'`, `'fitness_manual'`, and any sample with `is_manual == True` / `recording_method == 'manual'` from counting toward verified step/run/walk official challenges.
   - Block direct manual check-ins against step/run/walk challenge activities with HTTP `400`/`403` (`PermissionError`).
   - Keep official running rewards disabled and `1 Gold = 1,000 Silver = INR 1`.

---

## 4. Ownership Declaration

- **`BACKEND_WRITE_OWNERSHIP_RELEASED`**: This agent will not edit any file inside `/Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/backend` until write ownership is explicitly transferred back for final integration.
