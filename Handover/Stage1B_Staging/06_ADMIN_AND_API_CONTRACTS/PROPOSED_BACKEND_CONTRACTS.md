# Proposed Backend & Storage Contracts (For Windows Backend Agent)

> **Security & Authorization Invariants Across All Proposed Routes:**
> - **Authentication:** Every endpoint MUST require valid Bearer JWT (`Depends(get_current_user)`).
> - **Account Ownership:** Every query, insert, update, delete, or repeat-track operation MUST scope strictly by `current_user.user_id` derived from the verified JWT—never trusting client-supplied `account_id` query or body fields for cross-account access (`403 Forbidden` / `404 Not Found` on ownership mismatch).
> - **Schema Validation:** All FastAPI Pydantic models MUST enforce `model_config = ConfigDict(extra="forbid")` consistent with `htt-flutter` (`POST /api/nutrition/meals`), strict numeric/length bounds (`calories >= 0`, `days == 7`), and canonical server-side enum validation.

## 1. Saved Meals Endpoints (`/api/nutrition/saved-meals`)
- `GET /api/nutrition/saved-meals` -> `200 { "items": [SavedMeal] }` (scoped strictly by resolved canonical `user_id`)
- `POST /api/nutrition/saved-meals` -> `201 SavedMeal` (`name`, `default_meal_type`, `items[]`, `value_source`, `image_ref?`, Pydantic `extra="forbid"`)
- `PUT /api/nutrition/saved-meals/{saved_meal_id}` -> `200 SavedMeal` (enforces `owner_user_id == current_user.user_id`)
- `DELETE /api/nutrition/saved-meals/{saved_meal_id}` -> `204` (enforces `owner_user_id == current_user.user_id`)
- Repeat tracking calls existing `POST /api/nutrition/meals` (`source = "saved_meal"`) reusing the client's deterministic idempotency key (`submission_id` / `client_key`) across retries so existing idempotency, UCGE challenge slot qualification, and diary immutability apply uniformly without duplicates.

## 2. Personalization & Dietary Preferences (`/api/nutrition/personalization/preferences`)
- `GET /api/nutrition/personalization/preferences` -> `{ personalization_enabled, dietary_preferences: { diet_type, allergies[], allergen_groups[], excluded_ingredients[], medical_conditions[], fitness_goal, meals_per_day_preference, practical_cooking_level, has_explicit_health_consent }, snoozed_until_by_pattern: {}, suppressed_patterns: [] }`
- `PUT /api/nutrition/personalization/preferences` -> upserts account preferences cleanly (`extra="forbid"`, rejects invalid `allergen_groups` / `diet_type` values, never defaults missing preferences to `omnivore`).

## 3. Separate Versioned Meal Plans (`/api/nutrition/meal-plans`)
- `GET /api/nutrition/meal-plans/active` -> active `SevenDayMealPlan` (separate PG tables `nutrition_meal_plans` / `nutrition_meal_plan_slots`, zero foreign-key mutation into `nutrition_diary`!)
- `PUT /api/nutrition/meal-plans/{plan_id}` -> optimistic-locking update bound to `(plan_id, expected_version)` for single-slot swap (`day_number`, `meal_type`, returning `409 Conflict` if `expected_version` is stale), `is_confirmed = true`, or `is_cancelled = true`.
- Confirmed persistence response MUST be verified (`200 OK` + persisted `plan_id` / `version`) before client renders confirmation state.

## 4. Dynamic KliK & AI Admin Config (`GET /api/config/klik`, `/api/admin/klik/*`)
- Public-authenticated read (`GET /api/config/klik`, JWT required) returns `{ gemini_model: "gemini-flash-latest" (read-only), prompt_versions: { A..G }, ml_confidence: { food_gate_min: 0.40, clarification_gate: "low" }, meal_windows: { ... }, personalization: { enabled: true, min_evidence_daily: 3, min_evidence_weekly: 2, min_confidence: 0.55, stale_expiration_days: 30, time_window_tolerance_minutes: 90, snooze_hours: 18 }, notification_policy: { master_enabled: false, max_suggestions_per_day: 2, quiet_hours_default: "22:00-07:00", default_priority: "normal" }, kill_switch: false }`.
- Admin write endpoints (`/api/admin/klik/*`) MUST require canonical Admin RBAC role claims and write immutable audit log records.
