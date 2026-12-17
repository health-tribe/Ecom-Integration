# Phase W1 — Admin & Backend Developer Handover (Widgets)

**Date:** 2026-12-15  
**Scope:** Proposed Admin & backend contract requirements for dynamic Running and KliK Meal home-screen widgets. Admin and backend repositories were **not** accessed or modified.

---

## 1. Existing Flutter Capability vs. Proposed Backend Dependencies

- **Existing Flutter Capability (`VERIFIED`):**
  - `ChallengeWidgetService` & `StepWidgetRemoteConfig` already parse remote style tokens (`background_color`, `headline_text_color`, `subtext_color`, `progress_fill_color`, `progress_track_color`, `headline_template`, `subtext_template`, `cta_label`, `mascot_image_url`, `action_icon_url`, plus per-state `states` overrides).
  - `OfficialChallengeOverview` (`official_challenge_overview.dart`) provides challenge duration, goal, and activity types.
- **Proposed Backend / Admin Dependencies (`BACKEND_DEPENDENCY` / `PROPOSED`):**
  1. **Widget Template Registry:** Admin selection of `widget_family` (`running`, `meal`, `steps`), `supported_sizes` (`small`, `medium`), `theme_preset` (`ht_green`, `ht_turquoise_mint`), and `mascot_asset_id` (approved canonical IDs rather than arbitrary URLs).
  2. **State-Specific Motivational Content & Scheduling:** Admin-configurable message pools per `(activity_type, state, time_slot, size, language)` with `priority`, `start_hour` / `end_hour`, and `version`.
  3. **Placeholder Validation:** Backend/Admin should validate template placeholders (`{distance}`, `{target_distance}`, `{meals_logged}`, `{meal_target}`, `{current_day}`, `{total_days}`, `{streak}`) and forbid unapproved static reward/cashback strings (`Unlock Rs 500`, `Up to ₹500`).
  4. **Combined Challenge Activity Selection:** For challenges with both `RUNNING_DISTANCE` and `NUTRITION_DIARY`, expose `primary_widget_activity` or allow user selection in-app.
  5. **Publishing, Versioning & Rollback:** `config_version`, `min_app_version`, `published_at`, `expires_at`, and `is_active` for safe rollback without app updates.
  6. **Admin Preview Requirement:** Admin builder should preview all 4 layouts (`R-S`, `R-M`, `M-S`, `M-M`) with realistic metrics and long-string truncation checks before publishing.
