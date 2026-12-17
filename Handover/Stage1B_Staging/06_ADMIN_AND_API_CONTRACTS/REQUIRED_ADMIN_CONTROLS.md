# Required Web Admin Controls (`learn-hub` & `htt-flutter`)

> **Boundary Notice:** Actual Web Admin (`~/health-tribe-admin-host`) and Canonical Middleware (`~/health-tribe-middleware-reference`) were NOT edited in Stage 1B. This specification delivers implementation-ready screen and configuration requirements for the Admin and Windows backend agents.

## 1. KliK AI Prompt & Schema Registry Screen (`/admin/klik/prompts`)
- **Fields:** `task_code` (A–G + Pattern Break), `prompt_version`, `active_model` (**read-only / locked display**: `gemini-flash-latest`), `prompt_text`, `response_schema_version`, `status` (`DRAFT | VALIDATED | APPROVED | ACTIVE | ROLLED_BACK`), `effective_at`, `created_by`, `approved_by`.
- **Actions:** Create Draft -> Validate Syntax/Schema -> Approve -> Publish (`effective_at`) -> Rollback to prior version -> Emergency Kill Switch.
- **Guardrail:** Changing prompt config must **never** alter historical confirmed nutrition diary records or expose `GEMINI_API_KEY`. Must clearly distinguish canonical active server prompts (`scan-food-v1`) from staged client optimizations.

## 2. ML Confidence & Clarification Policy Screen (`/admin/klik/confidence`)
- Capability-specific controls only (never synthesize fake ML Kit OCR/Barcode scores):
  - `food_gate_label_confidence` (0.20–0.70, reconciled source default `0.40`, with fail-open on uncertain/empty & tableware labels)
  - `clarification_confidence_gate` (`low` only vs `medium|low`)
  - `manual_fallback_always_enabled` (locked `true`)
  - `personalization_min_confidence` (0.40–0.90, default `0.55`)

## 3. Meal Windows, Personalization & Notification Policy Screen (`/admin/klik/personalization`)
- **Meal Timing Windows & Targets:** Configurable window bounds (Breakfast/Morning/Lunch/Snack/Dinner), timezone handling, and non-clinical nutrition reference policies.
- **Pattern Thresholds (`MealPatternConfig`):** `min_evidence_daily`, `min_evidence_weekly`, `stale_expiration_days`, `time_window_tolerance_minutes`, `max_suggestions_per_day`, `snooze_hours`.
- **Future Widget & Notification Governance (Master-Disabled in Stage 1B):**
  - `notification_master_enabled` (**default `false`**, blocked from enabling until future Widget/Notification phase sign-off)
  - Timing windows, priority tier (`low | normal`), daily/weekly frequency caps (`max_suggestions_per_day`), quiet hours defaults, pending complaint suppression flag, notification expiry TTL (`expires_at`), and approved CTA label/route templates (`Track`, `Edit`, `Not today`, `Don't suggest again`).
- **Feature Toggles:** `saved_meals_enabled`, `pattern_suggestions_enabled`, `trend_insights_enabled`, `meal_planning_enabled`, `personalization_kill_switch`.
- Clear separation notice: UCGE official challenge meal-slot qualification stays in the existing UCGE Admin module.

## 4. AI Telemetry & Audit Log Tab (`/admin/klik/usage`)
- Aggregate-only counters per `task_code` & `prompt_version`: call count, schema validation failure rate, timeout rate, P50/P95 latency, estimated token usage. Zero customer meal photos, speech transcripts, or health records surfaced in Admin logs.
