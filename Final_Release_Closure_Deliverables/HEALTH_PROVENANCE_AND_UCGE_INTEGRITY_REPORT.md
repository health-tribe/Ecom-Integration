# HEALTH PROVENANCE & UCGE INTEGRITY REPORT

---

## 1. P0 `verified_value` Fallback Audit & Fix (`services/activity_adapters.py`) (**IMPLEMENTED_AND_VERIFIED**)

During review of all challenge activity ingestion paths (`routers/health.py`, `repositories/vitals.py`, `services/activity_adapters.py`, `routers/users.py`, `routers/activity.py`), a critical fallback vulnerability was discovered in `services/activity_adapters.py`:

- **Root Cause Found (`services/activity_adapters.py:541-544 & 580-584`):**
  1. `_is_vital_verified_automatic(metadata)` only checked `if verified_value is not None and float(verified_value) <= 0.0: return False` — allowing `verified_value = None` (e.g., legacy SQL rows, null/incomplete provenance rows) to pass if `recording_method == "automatic"`.
  2. `reconcile_user_vital_challenges._load()` then evaluated:
     ```python
     Decimal(str(row["verified_value"]))
     if row.get("verified_value") is not None and metric_lower in _MOVEMENT_VITAL_METRICS
     else Decimal(str(row["value"]))
     ```
     which fell back to qualifying the **entire `row["value"]`** whenever `verified_value` was `NULL`!
- **Fix Applied (`da55f60`):**
  - `_is_vital_verified_automatic` now explicitly rejects any movement vital (`steps`, `step`, `step_count`, `run`, `running`, `running_distance`, `walk`, `walking`, `distance`, `active_calories`, `exercise_time`, `active_minutes`, `calories_burned`, `workout_minutes`) unless `verified_value is not None and float(verified_value) > 0.0`.
  - `reconcile_user_vital_challenges._load` uses `Decimal("0")` (never `row["value"]`) for movement metrics when `verified_value is None`.
- **Verification (`test_canonical_final_closure.py::test_05`, `73/73`):**
  - Inserting a `user_vitals` row with `source='apple_health'`, `recording_method='automatic'`, `is_manual=False`, `value=9999`, `verified_value=NULL` and calling `reconcile_user_vital_challenges` produced **`0.0%` challenge progress**.
  - Posting via legacy `/api/users-v2/vitals` delegates to `build_guarded_vital_record`, storing `verified_value=0.0` and yielding `0.0%` challenge progress.

---

## 2. Metrics, Deduplication, Immutability & GPS Verification (**IMPLEMENTED_AND_VERIFIED**)

- **Supported Metrics (`/api/health/sync-hub`):** `steps`, `active_calories`, `active_minutes`, `distance`, `heart_rate`, `resting_heart_rate`, `hrv_sdnn`, `sleep` (with `sleep_stages` & `sleep_session_count`), `weight`, `systolic_bp`, `diastolic_bp`, `blood_glucose`, `spo2`, `temperature`.
- **Bucket Conservation & Zeros:** `verified + manual <= total` enforced (`HTTP 422` on overflow), `verified + manual + unknown_aggregate == total`, meaningful `0` readings (`has_steps=true, steps=0`) preserved distinctly from missing (`null`).
- **Source-wise & Day-wise Breakdown / No Double Counting:** Apple Watch + iPhone + Apple Health Manual deduplicated via `contributions_by_metric` (`is_deduplicated_excluded` ignored in totals, `raw_contributions_by_metric` retained), idempotent day/source upserts (`uq_user_vitals_user_metric_day_source`), timezone/day-key validation (`_CLOCK_SKEW_SECONDS` / `_validate_iana_timezone` in `routers/activity.py`).
- **Read-Only Protection:** Manual overwrite (`POST /api/health/vitals`) or manual delete (`DELETE /api/health/vitals/{id}`) of externally synced records blocked with **`HTTP 403`**.
- **Valid GPS Running (`run_section5_seeded_e2e.py`, `test_running_integrity.py`, `running_{offline_sync,storage_integrity}_test.dart`):**
  - 12 GPS points (`10s` intervals, `MAX_GPS_GAP_SECONDS=30`) with pause/resume (`15s` pause) completed with `validation_status: ACCEPTED`, `distance_metres: 277.99`, `challenge_sync_status: SYNCED`, visible in `/api/v1/activity/running/history`.
  - Official running rewards remain disabled (`is_running_rewards_enabled() == False`); `1 Gold = 1,000 Silver = INR 1` (`silver_per_gold=1000`, `paise_per_gold=100`).

---

## 3. Hardware Attestation Gap & Proposed Mitigation

- **Disclosed Gap:** Backend separates device-reported `"automatic"`, `"manual"`, and `"unknown_aggregate"` telemetry and blocks forged/missing fields from auto-qualifying, **but it does NOT perform cryptographic hardware or OS attestation (Apple App Attest / DeviceCheck or Google Play Integrity).** Client JSON asserting `recording_method="automatic"` + `source_id` + `device_model` is accepted at the API trust boundary.
- **Proposed Mitigation:** Integrate Apple App Attest / Google Play Integrity assertion verification headers on `/api/health/sync-hub` and `/api/v1/activity/steps/sync`, paired with anomaly velocity scoring before issuing challenge rewards.
