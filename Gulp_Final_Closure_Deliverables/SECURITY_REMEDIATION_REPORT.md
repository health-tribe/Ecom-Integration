# SECURITY REMEDIATION REPORT — GULP HYDRATION CLOSURE

**Repositories & Commits:**
- Backend: `canonical_repositories/backend` (`integrate/canonical-full-stack-closure` @ `6fa79e0`, base `20dc606`)
- Flutter App: `canonical_repositories/app` (`fix/p0-ai-quality-regression` @ `6435a47`, base `fb24e34`)
- Web Admin: `canonical_repositories/admin` (`integrate/stage5-final-admin` @ `a0397e4`, base `9effac2`)

---

## 1. Remediated P0 / P1 Security Findings

### Finding A1 — `retry_failed_settlement()` Unvalidated Bypass (`services/gulp_hydration_service.py`, `routers/hydration.py`)
- **Vulnerability / Risk:** Retry endpoint `POST /api/hydration/rewards/{task_code}/retry-settlement` risked initiating or re-issuing settlements without verifying genuine retry eligibility, completed qualification duration, live campaign/policy eligibility, fresh evidence, or per-user/campaign limits.
- **Remediation:**
  - Acquires row-level `FOR UPDATE` locks across `gulp_hydration_profiles`, `gulp_task_qualifications`, `gulp_reward_settlements`, and `gulp_reward_campaigns` inside an explicit atomic transaction.
  - Enforces: authenticated `user_id` ownership, `rewards_payout_enabled = True`, active campaign window, existing genuine `FAILED` or `RETRY_PENDING` `LIVE_LEDGER` settlement record (rejects `NOT_CONFIGURED`, premature `ACTIVE`, `INTERRUPTED`, `INELIGIBLE`, or clean un-attempted tasks with HTTP `409`), absence of an already-`CREDITED` transaction, elapsed `qualification_due_at`, task enablement, platform + membership eligibility, fresh widget/task configuration revalidation (`for_settlement=True`), `award_count < 1`, and `campaign_cap_silver`.
  - Uses canonical `WalletService` with deterministic idempotency keys.

### Finding A2 — `_fetch_live_campaign()` Fallback to Unpublished `DRAFT` Policies (`services/gulp_hydration_service.py`)
- **Vulnerability / Risk:** Falling back to `DRAFT`, `IN_REVIEW`, `ROLLED_BACK`, or `ARCHIVED` policies could expose unapproved reward configurations or allow reward qualification without Maker-Checker publication.
- **Remediation:**
  - `_fetch_live_campaign()` now queries **strictly** `status = 'PUBLISHED'`.
  - When no `PUBLISHED` campaign exists, returns a non-earning synthetic `NO_PUBLISHED_POLICY` structure so ordinary hydration water tracking, history, and personal goals continue uninterrupted while reward qualification is safely disabled (`CAMPAIGN_DISABLED`).

### Finding A3 — QA Simulation / Live Reward Leakage & Implicit Env Fallback (`services/gulp_hydration_service.py`)
- **Vulnerability / Risk:** Simulated evaluations could pollute live `EARNED` qualification state or wallet awards, and missing `APP_ENV` could default to enabling simulation.
- **Remediation:**
  - `_is_qa_simulation_authorized()` requires **both** explicit `APP_ENV` in `{"local", "test", "qa"}` (no implicit `"local"` default) **and** explicit `GULP_ENABLE_QA_SIMULATION=true`.
  - Unauthorized calls to `POST /api/hydration/rewards/evaluate` with `{"simulate": true}` return HTTP `403` (verified against live `http://192.168.1.16:8891` with `GULP_ENABLE_QA_SIMULATION` unset).
  - Authorized `SIMULATED_ONLY` writes to isolated `sim:gulp:...` settlement keys with `is_simulated = true`, `status = 'PENDING_VERIFICATION'` (never `EARNED`), `award_count = 0`, never increments live `earned_silver` (`CREDITED` only), and never consumes live one-time eligibility.

### Finding A4 — Admin Policy Enforcement & Web Platform Bypass (`schemas/hydration.py`, `services/gulp_hydration_service.py`)
- **Vulnerability / Risk:** `platform == "web"` bypassed platform allowlist checks; `membership_tiers`, `valid_from`/`valid_until`, `campaign_cap_silver`, `active_hours`, and `max_awards_per_user` needed strict enforcement.
- **Remediation:**
  - Removed the `platform == "web"` bypass.
  - Added `_get_user_membership_tiers()` querying `public.silver_club_memberships` for `silver_club` eligibility.
  - Added `_campaign_window_status()` distinguishing `CAMPAIGN_DISABLED` vs `EXPIRED`.
  - Locked `GulpTaskPolicyInput.max_awards_per_user: Literal[1] = 1` in Pydantic schema and made it read-only in Admin UI (`Max 1 lifetime award/user`), preventing repeat-award abuse via task toggling.
  - Enforced server-side `silver_amount` derivation and `1 Gold = 1,000 Silver = INR 1` invariant.

### Finding B — Generic / Unbound Widget Identifiers (`services/gulp_hydration_service.py`, `hydration_tracking_service.dart`)
- **Vulnerability / Risk:** Arbitrary strings such as `"gulp"` or `"hydration"` without account/device/freshness binding could spoof native widget installation for rewards.
- **Remediation:**
  - Removed generic `"gulp"` and `"hydration"` strings from allowlisted identifiers; restricted `TRUSTED_WIDGET_IDENTIFIERS_BY_PLATFORM` to:
    - `ios`: `{"healthtribehydrationwidget"}`
    - `android`: `{"com.healthtribe.app.hydrationwidgetprovider", "com.healthtribe.app/.hydrationwidgetprovider"}`
  - Requires structured `installed_widget_details`, persistent per-install `device_id`, `platform`, `evidence_captured_at_utc`, and `evidence_source`.
  - Enforces point-in-time freshness TTLs (24h active revalidation, 6h settlement gate) and transitions stale/removed widgets to `INTERRUPTED` (`widget_removed`). Explicitly documents native OS limitation via `widget_reliability_note` (`WidgetKit` / `AppWidgetManager` snapshots prove point-in-time presence, not continuous 48h telemetry).

### Finding E — Authoritative Clinician Fluid Restriction Override (`routers/hydration.py`, `services/gulp_hydration_service.py`, Flutter `gulp_daily_goal_screen.dart`)
- **Vulnerability / Risk:** Client `PUT /api/hydration/goal` requests could potentially overwrite or disable clinician-directed fluid restrictions.
- **Remediation:**
  - Added Admin/clinician endpoint `PUT /api/admin/stage3/gulp/users/{target_user_id}/clinician-limit` (audited in `stage3_config_audit_log`, automatically clamps existing `daily_goal_ml`).
  - Migration `20261218_02_gulp_security_hardening.sql` adds `clinician_limit_authoritative`, `clinician_limit_set_by`, and `clinician_limit_updated_at` on `public.gulp_hydration_profiles`.
  - Client `PUT /api/hydration/goal` rejects attempts to disable or exceed an authoritative clinician limit with HTTP `403`/`422`, and Flutter locks UI controls accordingly when `clinicianLimitAuthoritative == true`.
