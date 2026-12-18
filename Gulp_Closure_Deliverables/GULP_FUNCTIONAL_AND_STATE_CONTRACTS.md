# GULP FUNCTIONAL & STATE CONTRACTS

## 1. Account-Scoped Hydration Snapshot (`GET /api/hydration/state`)

Verified against live canonical backend (`http://192.168.1.16:8891/api/hydration/state?timezone=Asia/Kolkata`, `200 OK`):

- **Top-level fields:** `account_id`, `local_date_key`, `timezone` (validated IANA TZ), `server_now_utc`, `last_synced_at_utc`, `today`, `profile`, `campaign`, `tasks` (and reward history/liability summary fields as configured by the active snapshot contract).
- **`today` aggregate:**
  - `recorded_ml`: combined total (`manual_ml + external_ml`)
  - `manual_ml`: user-logged (`manual`, `widget`, `offline_sync`)
  - `external_ml`: read-only health platform imports (`apple_health`, `healthkit`, `health_connect`)
  - `daily_goal_ml`, `remaining_ml`, `goal_configured`, `progress_ratio`, `log_count`, `last_logged_at_utc`
- **`profile` preferences & device/notification signals:**
  - `daily_goal_ml` (clamped `250..6000`), `is_custom_goal`, `clinician_restricted`, `clinician_max_ml`
  - `curtain_seen_count`, `curtain_dismissed_at_utc`, `should_show_curtain`
  - `reminders_enabled`, `reminder_interval_minutes` (`0|30|60|90|120`), `window_start_hhmm`, `window_end_hhmm`, `planned_nudges_per_day`
  - `alerts_enabled`, `os_notification_permission` (`not_requested|granted|denied|permanently_denied|unavailable`)
  - `widget_disabled_by_user`, `widget_preferred_size` (`small|medium`), `widget_verification_status`, `widget_verified_platform`
- **`campaign` pinned or published policy:**
  - `campaign_code` (`gulp_hydration_v1`), `policy_version`, `status`, `feature_enabled`, `rewards_payout_enabled`, `curtain_enabled`, `widget_enabled`, `campaign_cap_silver`, `currency_invariant` (`1 Gold = 1,000 Silver = INR 1`), `tasks_config`

## 2. Idempotency & Provenance Contracts

1. **Water Intake Logs (`POST /api/hydration/logs` & `/logs/batch`):**
   - Strictly rejects extra fields (`ConfigDict(extra="forbid")`), bounds `amount_ml` to `10..4000`, validates IANA timezone, and requires `user_confirmed = true` for manual/widget/offline sources.
   - Enforces `(user_id, client_entry_id)` idempotent replay and external `source_record_id` deduplication so offline retries never double-count.
   - Rejects future client timestamps beyond clock-skew tolerance.
   - `PATCH /api/hydration/logs/{log_id}` and `DELETE /api/hydration/logs/{log_id}` enforce account ownership AND return `403 EXTERNAL_HEALTH_RECORD_READ_ONLY` when targeting `apple_health`/`healthkit`/`health_connect` entries.
   - Syncs daily `water_intake` rows into `public.user_vitals` (`manual` vs `external`) and invokes `reconcile_user_vital_challenges` inside the existing UCGE adapter path.
2. **Clinician-Directed Fluid Restrictions:**
   - Setting `clinician_restricted: true` with `clinician_max_ml` enforces server-side rejection (`422`) when `daily_goal_ml > clinician_max_ml` (never imposes a mandatory 3L goal or incentivizes excessive consumption).
3. **Honest Widget Verification (`POST /api/hydration/widget/verify`):**
   - `WidgetVerificationRequest` carries `installed_widgets` and `evidence_available`. An empty `installed_widgets` list keeps `widget_verification_status` honest (`NOT_DETECTED` / pending verification) rather than awarding completion on toggle alone.
4. **Notification Scheduling Separation (`GulpReminderScheduler`):**
   - Uses dedicated notification ID range `650000..650999` (disjoint from Pink/social Ping or general campaigns), cancels all pending reminders when `reminders_enabled` is false or during account logout/switch (`AuthSessionCleanupCoordinator`), and respects OS permission, quiet hours (`22:00..06:00`), user timezone, and Admin `daily_cap` / `min_gap_minutes`.
