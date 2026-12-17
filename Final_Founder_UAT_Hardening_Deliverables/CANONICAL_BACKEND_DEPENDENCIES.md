# CANONICAL BACKEND DEPENDENCIES & HANDOFF REFERENCE

**Ownership Status:** **`BACKEND_WRITE_OWNERSHIP_RELEASED`**  
**Full Handoff Document:** [BACKEND_OWNERSHIP_HANDOFF.md](file:///Users/nirmalapanchole/health-tribe-integrations/Final_Founder_UAT_Hardening_Deliverables/BACKEND_OWNERSHIP_HANDOFF.md)  
**Target Repo & Branch:** `canonical_repositories/backend` -> `integrate/canonical-full-stack-closure` @ `4185520d35f8d259a369d310f7f3d9469daf1bac` (cleanly combines `integrate/stage5-final-backend` `e3af7e2` with `origin/local-testing` `612d7dc`; `0` dirty files).

---

## Summary of Parity Items Owned by Canonical Backend Agent

1. **Nutrition Diary & Saved Meals (`routers/nutrition.py`, `routers/stage3_config.py`):**
   - Add `client_entry_id` idempotent deduplication to `POST /api/nutrition/diary` + unique partial index on `public.nutrition_diary`.
   - Ensure `SavedMealsService` contract parity with `nutrition_saved_meals` (`20261217_01_stage3_dynamic_configuration.sql`).
2. **7-Day Meal Plans & Version-Bound Grocery Lists (`routers/nutrition.py` + PostgreSQL additive/DOWN migrations):**
   - Implement `GET`/`POST /api/nutrition/meal-plans` with `plan_id`, `version` conflict checks (`409` on stale overwrite), `target_daily_calories`, `sync_state`, `updated_at`.
   - Implement `GET`/`POST /api/nutrition/grocery-lists` strictly keyed by `(user_id, plan_id, plan_version)` with `?plan_id=...&plan_version=...` filtering. Never log diary meals or award challenge rewards when saving plans/lists.
3. **AI Runtime Transparency & Regional Prompt Parity (`routers/nutrition.py`):**
   - Fix `routers/nutrition.py:1387–1389` (`parse_voice` bare `except` returning `null`!) so live AI failures return clean retryable HTTP error responses without silent fallbacks.
   - Apply `"English, Hindi, and Hinglish (including Devanagari)"`, anti-substitution, anti-omission (`Besan ki Roti`, `Gavar Sabji`, `Dahi`, `Dal`), and multi-turn `previous_items` context cleanly using `gemini-flash-latest`.
4. **Health Sync Hub & Provenance Immutability (`routers/health.py`, `repositories/vitals.py` + PostgreSQL additive/DOWN migrations):**
   - Add `POST /api/health/sync-hub` storing `hrv_sdnn`, `sleep_stages`, `sleep_session_count`, `source_name`, `source_id`, `device_model`, `recording_method`, `is_manual`, `source_apps`, `contributions_by_metric`, `day_key`.
   - Preserve meaningful zeros when `has_*` flags are true, preserve multi-source attribution without collapsing to `source_apps[0]`, and enforce **HTTP `403`** on manual `POST`/`DELETE` mutations targeting externally synchronized records.
5. **UCGE Challenge Source Filter (`services/activity_adapters.py`):**
   - Exclude `'manual'`, `'fitness_manual'`, and `is_manual = TRUE` vitals from official step/run/walk challenge qualification, keeping official running rewards disabled and `1 Gold = 1,000 Silver = INR 1`.
