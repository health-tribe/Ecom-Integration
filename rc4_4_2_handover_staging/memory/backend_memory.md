# Health Tribe — Challenges V2 & Klik Your Meal Implementation Memory

## 1. Project Architecture and Technology Stack
- **Backend Framework**: FastAPI (`4.2.3`) in `c:\aws_Local_testing\backend` (`main.py`).
- **Database**: PostgreSQL via `psycopg2` direct connections (`repositories.profiles._get_connection` / `core.database.get_connection` reading `DATABASE_URL` or `DIRECT_URL`).
- **Authentication & Identity**: `auth_deps.get_current_user` (Local JWT & AWS Cognito) resolving strictly to canonical UUIDs via `canonical_identity.resolve_many_to_canonical_strict` and `account_lifecycle`. Admin endpoints use `routers.admin.require_admin_role` (`user_roles.role = 'admin'`). Multi-alias reads use `canonical_identity.get_linked_user_ids(user_id)`.
- **Storage & Cache**: `integrations/storage.py` & `storage_service.py` (`LOCAL_STORAGE_ENABLED=true` or S3); `core/redis.py` (`NullRedis` when `REDIS_URL` is unset).
- **AI Meal Scan (Klik)**: Google Gemini via `routers/nutrition.py` (`POST /api/nutrition/scan-food`, `POST /api/nutrition/inference/{id}/rerun`), persisted in `ai_inferences` and `user_events`.

## 2. Historical Implementation Gaps (Resolved vs Remaining)
- **Resolved in Phases 3–6, Phase 9 & Phase 10**:
  1. Nutrition-to-challenge bridge was absent (`routers/nutrition.py` never called `services/official_challenge_activity.py`).
  2. Multi-challenge automatic dispatcher for `NUTRITION_DIARY` was missing.
  3. `ai_scan` provenance was unverified (`source="ai_scan"` could be spoofed without a completed `nutrition_image` `ai_inferences` row).
  4. Multi-food single-scan deduplication, `REVERSE` deletion/edit re-evaluation, overall `evaluate_completion_rule` execution, and `challenge_participants.progress`/`status` updates were missing.
  5. Official `GET /enrollments` and `GET /{challenge_id}/progress` endpoints did not exist.
  6. Phase 9 discovered & fixed: (a) `DiaryEntryUpdate` ignored `date` modifications, (b) `_persist_user_event_best_effort` failure caused subsequent `reconcile_nutrition_diary_challenges` runs to revoke legitimate Klik meals, (c) expired incomplete challenges (`today_local > last_day`) returned `ONGOING` instead of `EXPIRED`, and (d) `verify_official_challenges.py` asserted stale `/official/available` key set before `image_url`/`is_svg` were added in `bb18a9d`.
  7. Phase 10 added automatic reconciliation-failure recovery (1 inline retry on nutrition diary `POST`/`PUT`/`DELETE` via `_reconcile_nutrition_after_write`, plus read-through recovery `recover_pending_nutrition_challenges` on `GET /official/{id}/progress` and `GET /official/enrollments`) without introducing new DB tables, queues, or workers, and produced `docs/klik_meal_api_contract.md`.
- **Remaining Gaps**:
  - Admin API/UI for configuring `challenge_rewards` and toggling `challenges.is_reward_enabled`.
  - DB `challenge_rewards.trigger_type` constraint lacks a `JOIN` / `ENROLLMENT` trigger type for joining rewards.
  - `REVERSAL_RECOVERY` clawback for `PARTIAL`/`PENDING` reversals when a user spends coins before reversing and earns coins later.

## 3. Current Implemented Functionality
- **Admin Challenge Management** (`routers/challenges.py`, `repositories/challenges.py`):
  - `POST/GET/PUT/DELETE /api/challenges-v2/admin/instances*`, `publish`, `withdraw`, `card-image`.
  - `AdminChallengeActivity.validate_source_filter` enforces `NUTRITION_DIARY` `source_filter` keys (`meal_type`, `source`) and exact DB values (`breakfast|lunch|dinner|snacks`, `manual|ai_scan|search|voice`).
- **Official Challenge Discovery, Enrollment & Progress**:
  - `GET /api/challenges-v2/official/available` (Discover catalog)
  - `GET /api/challenges-v2/official/{challenge_id}/overview`
  - `POST /api/challenges-v2/official/{challenge_id}/join`, `POST /api/challenges-v2/official/{challenge_id}/quit`
  - `GET /api/challenges-v2/official/enrollments` (alias `GET /api/challenges-v2/enrollments`, registered before `/{challenge_id}`)
  - `GET /api/challenges-v2/official/{challenge_id}/progress` (alias `GET /api/challenges-v2/{challenge_id}/progress`) — invokes `recover_pending_nutrition_challenges` before 4-query bulk load (zero N+1), returns `COMPLETED | MISSED | CURRENT | UPCOMING` days, `COMPLETED | PENDING` activities, dynamic `current_streak` / `longest_streak` via `calculate_protected_streak`, and `ONGOING | COMPLETED | ABORTED | EXPIRED` challenge status.
- **Klik Meal Provenance, Reconciliation, Recovery & Reversal** (`routers/nutrition.py`, `services/official_challenge_activity.py`):
  - `POST /api/nutrition/diary`, `PUT /api/nutrition/diary/{entry_id}` (supports `date` updates and reconciles both old and new dates), and `DELETE /api/nutrition/diary/{entry_id}` call `_reconcile_nutrition_after_write` (which runs `reconcile_nutrition_diary_challenges` with 1 immediate inline retry and stays non-blocking on double failure).
  - Read-through recovery `recover_pending_nutrition_challenges` (called on `get_official_challenge_progress` and `list_official_challenge_enrollments`) detects un-reconciled `nutrition_diary` creates/updates (`cdp.id IS NULL OR COALESCE(nd.updated_at, nd.created_at) > cdp.updated_at`) and missing deletes (`NOT EXISTS (SELECT 1 FROM public.nutrition_diary ...)` under `REVERSE`) and reconciles affected dates automatically without user re-capture.
  - Locks `challenge_participants` with `FOR UPDATE OF p`, enforces `[first_day, last_day]` and `target_date <= today_local`, verifies `ai_scan` against `user_events` + `ai_inferences` (`inference_type='nutrition_image'`, `status='completed'`, user-owned, matching local scan date or `<= 30m` midnight grace) with `known_inferences` fallback + automatic `user_events` provenance repair if `_persist_user_event_best_effort` fails.
  - Deduplicates multi-item scans via `source_reference_id = f"scan:{original_inference_id or inference_id}"` and limits one scan to one `(activity_date, meal_type)`.
  - Evaluates `evaluate_completion_rule`, updates `challenge_participants.progress` & `status`, and processes idempotent `challenge_reward_claims` / `coin_transactions` (`EARN` & `REVERSAL`) when `is_reward_enabled = TRUE`.

## 4. Database Tables and Relationships (Verified Live PostgreSQL)
- Challenge engine: `challenges`, `challenge_config_versions`, `challenge_activities`, `challenge_participants`, `challenge_activity_logs`, `challenge_daily_progress`, `challenge_streak_recoveries`, `challenge_counter`, `challenge_rewards`, `challenge_reward_claims`, `user_coin_wallets`, `coin_transactions`.
- Nutrition & AI provenance: `nutrition_diary` (`meal_type` in `breakfast|lunch|dinner|snacks`, `source` in `manual|ai_scan|search|voice`), `ai_inferences`, `user_events`.

## 5. Reward Architecture Audit (Analysis Only — No New Reward Implementation)
1. **Configurable Joining Reward (50 Tribe Points)**:
   - **DB Migration Required**: `challenge_rewards_trigger_type_check` currently allows only `('DAILY_COMPLETION', 'CONSECUTIVE_DAYS', 'TOTAL_COMPLETED_DAYS', 'ACTIVITY_COMPLETION')`; `chk_reward_trigger_value` must also allow `trigger_value >= 0` for `'JOIN'`/`'ENROLLMENT'`.
   - **Backend Change**: Invoke reward disbursement on `inserted is not None` inside `join_official_challenge` (using `claim_key = "join"`, `idempotency_key = f"challenge-reward:{participant_id}:{reward_id}:join"`).
2. **Configurable Completion Reward (250 Tribe Points)**:
   - **DB Schema**: Already supported (`CONSECUTIVE_DAYS` or `TOTAL_COMPLETED_DAYS`) and implemented in `_sync_participant_rewards` when `challenges.is_reward_enabled = TRUE`.
3. **Admin API Reward Configuration**:
   - **Required Changes**: Extend `AdminChallengeCreate` (`extra="forbid"`) with optional `is_reward_enabled` and `rewards` list (`AdminChallengeReward`), persist `challenge_rewards` rows in `create_official_challenge` / `update_official_challenge`, validate `activity_code` / `trigger_type` in `publish_official_challenge`, and include `rewards` in `get_official_challenge_configuration`.
4. **Idempotent Coin Transactions**:
   - Enforced via `challenge_reward_claims` `UNIQUE (participant_id, reward_id, claim_key)`, `user_coin_wallets` `SELECT ... FOR UPDATE`, and `coin_transactions` `UNIQUE (user_id, idempotency_key)`.
5. **Reward Reversal and Recovery**:
   - `REVERSE` policy reversal inserts negative `REVERSAL` transactions clamped to `wallet.balance` (since `user_coin_wallets_balance_check` enforces `balance >= 0`), setting `PARTIAL` or `PENDING` if user already spent coins. Automated `REVERSAL_RECOVERY` clawback on future `EARN` credits is not yet implemented.

## 6. Verified vs Unverified Functionality & Scenario-Wise Test Matrix

| Scenario | Status | Evidence |
|---|---|---|
| Create 4-day & 30-day Klik challenges (HTTP 201 + DB) | **PASS** | `run_phase9_e2e.py` (uvicorn :8099) & `test_02` |
| Unsupported `NUTRITION_DIARY` `source_filter` rejected (422) | **PASS** | `test_01` |
| Publish, Discover `/official/available`, Join, Overview | **PASS** | `run_phase9_e2e.py`, `test_02`, `verify_official_challenges.py` (19/19) |
| Fetch progress after join (4 days & 30 days) | **PASS** | `run_phase9_e2e.py` & `test_02` |
| Real `POST /api/nutrition/scan-food` HTTP call with 3 real food photos (Breakfast/Lunch/Dinner) -> `ai_inferences` `status="completed"` -> `POST /diary` -> `1/3 -> 2/3 -> 3/3` Day 1 `COMPLETED`, `25%`, DB verification | **PASS** | Phase 10 `run_phase10_real_food_e2e.py` against live `uvicorn :8098` (real Gemini Vision results; no manual DB inference inserts) |
| Save Breakfast -> 1/3, Lunch -> 2/3, Dinner -> 3/3 Day 1 `COMPLETED` + DB rows | **PASS** | `run_phase10_real_food_e2e.py`, `run_phase9_e2e.py`, & `test_03` |
| Missing `inference_id` (`source="ai_scan"` spoof) | **PASS** | `test_03` (201 diary, 0/3 progress) |
| Invalid / non-existent `inference_id` | **PASS** | `test_03` (400 rejected, 0/3 progress) |
| `not_food` `inference_id` | **PASS** | `test_03` & Phase 9 `run_phase9_e2e.py` (201 diary, 0/3 progress) |
| `inference_id` belonging to another user | **PASS** | `run_phase9_e2e.py` (HTTP 400) |
| Manual, voice, search meal logging | **PASS** | `test_03` & `test_06` (0/3 progress) |
| Reuse 1 inference across Breakfast & Lunch | **PASS** | `test_03` (Breakfast only) |
| Multiple food items from 1 scan | **PASS** | `test_03` (3 items -> 1 `COUNT`) |
| Duplicate meal save request | **PASS** | `test_06` (1 activity credit) |
| Concurrent meal submissions (4 threads) | **PASS** | `test_05` |
| Nutrition diary save failure | **PASS** | `test_03` (400 -> 0 progress) |
| `_persist_user_event_best_effort` failure resilience | **PASS** | `test_07` (fallback + `user_events` repair survives subsequent reconcile) |
| Challenge reconciliation failure (create & delete) + automatic read-through recovery | **PASS** | `test_07` (`POST`/`DELETE` inline retry fails non-blockingly -> `GET /official/{cid}/progress` recovers without re-capture) |
| Meal deletion (last dinner vs 1 of 2 breakfasts) | **PASS** | `test_03` & `test_06` |
| Meal `meal_type` modification (`PUT /diary/{id}`) | **PASS** | `test_06` (Breakfast revoked, Lunch completed) |
| Meal `date` modification (`PUT /diary/{id}` old & new dates) | **PASS** | `run_phase9_e2e.py` & `test_07` |
| Future-date submission | **PASS** | `test_03` & `test_07` (excluded) |
| Missed-day without subsequent activity | **PASS** | `test_04` (`MISSED`, `current_streak == 0`) |
| Challenge expiry without subsequent activity | **PASS** | `test_08` (`status == "EXPIRED"`, `MISSED` days, `current_streak == 0`) |
| Unauthorized progress & diary delete access (401/403) | **PASS** | `run_phase9_e2e.py` & `test_02`/`test_03` |
| Complete 4-day challenge, idempotent reward, restart, & `REVERSE` rollback | **PASS** | `test_05` |
| Generic engine (`SOCIAL` buddy, `USER_VITAL` `SUM`/`MAX`, `AT_LEAST`, `ANY`, `TOTAL_DAYS`, protected streak) | **PASS** | `test_08` |
| Existing challenge unit & verification suites (Phase 10 final edit) | **PASS** | 20/20 challenge `unittest` + 19/19 `verify_official_challenges.py` |
| Isolated `unittest discover -s tests -p "test_*.py"` | **PASS (challenges) / FAIL-ERR (unrelated)** | 237 tests ran in 30.794s: **0 challenge failures**; 5 failures + 38 errors in unrelated tests (missing `pytest`/`glide_shared` and stale Cognito/OTP mocks) |
| Legacy 250-endpoint script (`tests/integration/test_all_endpoints.py`) | **BLOCKED / NOT RUN** | Hardcoded to remote Supabase `https://xsxxbefvxhihtmufgsop.supabase.co` & non-local account |

## 7. Failed Test Cases
- **Challenge suites (`test_klik_your_meal_challenge`, `test_official_challenge_overview`, `test_challenge_card_media`, `test_challenge_canonical_write_safety`, `test_challenge_alias_reads`) & `verify_official_challenges.py`**: **None** (20/20 + 19/19 passed after final edit).
- **Full `unittest discover -s tests -p "test_*.py"` (237 tests)**: 5 failures + 38 errors, all in **unrelated** modules:
  - Missing `pytest` in `.venv` (`test_account_deletion_otp_errors`, `test_chia_*`, `test_cognito_*`, `test_mobile_first_*`, `test_moderation_*`, `test_p0_*`, `test_social_*`, `test_story_media_postgres_behavior`, `integration.test_bulk_exercises`).
  - Missing `glide_shared` in `.venv` (`test_glide_driver.test_set_ttl_uses_glide_expiry_keyword`).
  - Stale Cognito/OTP mock attributes/expectations (`test_auth_identity_behavioral_regression`, `test_aws_otp_mobile_behavior`, `test_cognito_mobile_first_resolution`, `test_p0_otp_credentials_safety`).

## 8. Pending Product Decisions
1. Whether to add admin API/UI support for `challenge_rewards` and a DB migration adding `'JOIN'`/`'ENROLLMENT'` to `challenge_rewards.trigger_type` for the 50-point joining reward.
2. Whether `REVERSAL_RECOVERY` clawback on future `EARN` credits should be implemented for users who spend earned coins before evidence reversal.
3. Whether `status == "EXPIRED"` requires a persisted `challenge_participants` status transition or remains dynamically derived on read.

## 9. Files Modified
- `routers/challenges.py`
- `repositories/challenges.py`
- `services/official_challenge_activity.py`
- `routers/nutrition.py`
- `verify_official_challenges.py`
- `tests/test_klik_your_meal_challenge.py`
- `docs/klik_meal_api_contract.md` (created Phase 10 frontend/admin API handover)
- `memory.md`

---

## 10. Dynamic Step-Based Challenges Implementation (Phases 1–11)

### Audit Findings & Architecture
- **Pre-existing codebase scan**: No existing daily cumulative step snapshot table existed (`user_vitals` stores point-in-time vitals; `challenge_participants.steps_logged` + `routers/transformation.py` are separate legacy Social/workout helpers left untouched).
- **Challenge engine reuse**: Existing `challenges`, `challenge_config_versions`, `challenge_activities`, `challenge_activity_logs`, `challenge_daily_progress`, `challenge_participants`, `evaluate_activities`, `evaluate_completion_rule`, and `calculate_protected_streak` are fully reused without duplicating endpoints or tables.

### Database Changes & Migration (`migrations/sql/20261126_step_challenges.sql`, Applied to Local PostgreSQL)
- **New Table `public.user_daily_steps`**:
  - `id uuid PRIMARY KEY DEFAULT gen_random_uuid()`, `user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE`, `activity_date date NOT NULL`, `step_count integer NOT NULL CHECK (step_count >= 0)`, `source varchar(64) NOT NULL CHECK (source IN ('HEALTH_CONNECT', 'APPLE_HEALTHKIT'))`, `timezone varchar(100) NOT NULL CHECK (btrim(timezone) <> '')`, `recorded_at timestamptz NOT NULL`, `created_at`, `updated_at`.
  - Unique constraint `uq_user_daily_steps_user_date UNIQUE (user_id, activity_date)`, indexes `idx_user_daily_steps_activity_date` and `idx_user_daily_steps_user_recorded_at`.
- **Constraint Extension on `public.challenge_activities`**:
  - Updated `challenge_activities_source_type_check` to allow `'STEP_COUNT'` alongside existing source types.
- **Erasure Registry (`services/account_erasure_service.py`)**: Added `ErasureTarget("fitness", "user_daily_steps", ("user_id",), DELETE)`.

### Step Ingestion & Challenge Integration
- **`repositories/activity.py`**: `upsert_user_daily_steps` (uses `pg_advisory_xact_lock` + `FOR UPDATE` Latest-Timestamp-Wins upsert supporting upward & downward corrections; returns `"SYNCED"`, `"DUPLICATE"`, `"STALE_IGNORED"`, or raises `StepSnapshotConflictError` -> `409 Conflict` on equal-timestamp conflicting snapshots) and `get_user_daily_steps_range`.
- **`routers/activity.py`** (mounted at `/api/v1/activity` in `main.py`):
  - `POST /api/v1/activity/steps/sync`: Strict canonical JWT auth (`extra="forbid"`, `StrictInt`, configurable `STEP_SYNC_MAX_DAILY_STEPS=200000`, `STEP_SYNC_MAX_BACKDATE_DAYS=7`, strict IANA `zoneinfo.available_timezones()`, future check, `recorded_at` local-date match), persists `user_daily_steps`, runs `_reconcile_steps_after_sync` (1 inline retry; returns `"SYNCED_PENDING_RECONCILIATION"` on double failure without losing step data).
  - `GET /api/v1/activity/steps/today`: Distinguishes recorded `0` steps (`has_data=True, steps=0`) from unsynchronized days (`has_data=False, steps=None`).
  - `GET /api/v1/activity/steps/history`: Chronological range query bounded to `<= 90` days.
- **`services/official_challenge_activity.py`**:
  - Extracted `_fetch_official_participants_for_update` shared by Klik & Step reconciliation.
  - Added `reconcile_step_challenges` & `recover_pending_step_challenges`:
    - Reuses single `user_daily_steps` snapshot across all eligible `STEP_COUNT` challenges simultaneously (`challenge_activity_logs` keyed by `(participant_id, activity_id, 'STEP_COUNT', 'steps:YYYY-MM-DD')`).
    - **Zero/REVOKE handling**: Respects `challenge_activity_logs_completed_value_check` (`completed_value > 0`) by updating status to `'REVOKED'` rather than writing `0`.
    - **RETAIN vs REVERSE**: Under `RETAIN`, once an activity hits `target_value`, downward corrections retain the earned `COMPLETED` log while `user_daily_steps` reflects the corrected raw count; under `REVERSE`, downward corrections overwrite/revoke logs and recompute days/streaks/completion.
    - **First-day & Terminal policies**: Counts steps recorded earlier on enrollment's `first_day` (`first_day <= activity_date <= min(today_local, last_day)`), excludes `< first_day`, rejects cross-timezone mismatches (`uds.timezone != str(tz)`), and never reopens `EXPIRED` (`today_local > last_day`), `ABORTED`, or `RETAIN` `COMPLETED` challenges.
- **`routers/challenges.py` & `repositories/challenges.py`**:
  - Added `'STEP_COUNT'` to `AdminChallengeActivity.source_type` (`MAX`/`SUM` aggregation allowed, `COUNT` rejected, `source_filter` accepts `{}` or `{"source": "HEALTH_CONNECT" | "APPLE_HEALTHKIT"}`).
  - Triggered `recover_pending_step_challenges` on `join`, `get_official_challenge_progress`, and `list_official_challenge_enrollments`.
  - Extended `get_official_challenge_progress` activities with backward-compatible quantitative fields (`activity_name`, `current_value`, `remaining_value`, `target_unit`, `progress_percentage`, `is_completed`, `IN_PROGRESS` status for partial steps, and `last_synced_at` / `source` on step challenges) while keeping all Klik fields and `PENDING | COMPLETED` statuses intact.

### Step Challenge Verification Results & Hardening (Tasks 1–10)
- **Additional Migration (`migrations/sql/20261126_challenge_participants_integrity.sql`, Applied to Local PostgreSQL)**:
  - Audited orphan `challenge_participants` rows (`0` found in local DB) and added `fk_challenge_participants_user_profile` (`FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT`) without weakening strict `resolve_many_to_canonical_strict`.
  - Updated `services/account_erasure_service.py`: `"social_graph"` deletes non-financial child rows (`challenge_daily_progress`, `challenge_activity_logs`, `challenge_streak_recoveries WHERE coin_transaction_id IS NULL`) before `challenge_participants` (preserving reward/coin ledgers); `"auth"` rejects erasing `user_identity_links` out of order if `challenge_participants` still exist.
  - Updated `routers/challenges.py`: `send_challenge` (`POST /api/challenges-v2/send`) now enforces `resolve_many_to_canonical_strict([user_id, *body.friend_ids])` before inserting `challenge_participants` (`400` if unmapped).
- **Controlled Application Clock & Log Semantics Audit**:
  - Added single `current_utc_now()` hook in `services/official_challenge_activity.py` (used by `routers/activity.py`, `repositories/challenges.py`, and `services/official_challenge_activity.py`) so multi-day step progression (`Day 1 -> Day 4 -> Day 5 EXPIRED`) is deterministically testable without modifying OS time.
  - Audited `challenge_activity_logs.status`: PostgreSQL `CHECK` permits only `('COMPLETED', 'REVOKED')` (`completed_value > 0`). In `challenge_activity_logs`, `'COMPLETED'` marks an active (non-revoked) reported contribution row (e.g., `6,800` or `9,999`); quantitative daily target completion (`completed_value >= target_value`) is always evaluated by `evaluate_activities()` and `get_official_challenge_progress()`.
- **Latest Verification Results (After Final Code & Test Edits)**:
  - `tests.test_step_challenges` (8 integration tests including `test_06` 9,999-step boundary / log semantics / `RETAIN` correction, `test_07` 4-day controlled-clock completion & Day 5 expiry, `test_08` orphan prevention / erasure / `send_challenge` guard) + `test_klik_your_meal_challenge` + `test_official_challenge_overview` + `test_challenge_card_media` + `test_challenge_canonical_write_safety` + `test_challenge_alias_reads` + `test_three_feature_canonical_boundary` + `test_p0_custom_challenge_handlers`: **36/36 PASS** (`Ran 36 tests in 66.776s`).
  - `verify_official_challenges.py`: **19/19 PASS**.
  - Live `uvicorn` HTTP verification (`127.0.0.1:8098`, signed local JWTs, disposable records): **PASS** (`9,999` -> `IN_PROGRESS` `remaining_value=1`; `10,500` -> Day 1 `COMPLETED`; downward `6,800` under `RETAIN` keeps `current_value=10,500` `COMPLETED` while `GET /steps/today` returns `6,800`; `orphans=0`, `leftover_users=0`, `leftover_challenges=0`).
  - Broader `python -m unittest discover -s tests -p "test_*.py"`: **245 tests ran in 66.001s**, pre-existing `failures=5, errors=38` unchanged vs prior baseline (`242` tests, `failures=5, errors=38`; 0 challenge/step regressions).
- **Frontend API Handover**: Updated `docs/steps_challenge_api_contract.md` with DB log semantics, orphan/erasure guarantees, anti-cheat roadmap (Play Integrity / App Attest, manual-entry filtering via `recordingMethod` / `HKMetadataKeyWasUserEntered`, velocity checks, anomaly logging), and verified test results.
- **Files Created/Modified for Step Challenges**: `migrations/sql/20261126_step_challenges.sql`, `migrations/sql/20261126_challenge_participants_integrity.sql`, `repositories/activity.py`, `routers/activity.py`, `main.py`, `routers/challenges.py`, `repositories/challenges.py`, `services/official_challenge_activity.py`, `services/account_erasure_service.py`, `tests/test_step_challenges.py`, `docs/steps_challenge_api_contract.md`, `memory.md`.

---

## 11. Backend Media Architecture Audit & Approved Plan (2026-12-03 — Documentation Only)

### Confirmed Facts (Verified in Code, Config & Local PostgreSQL)
- **Discovery `avatar_url: null` Root Causes (`healthtribe` DB, 30 profiles):**
  1. **Sanitizer mismatch (`Health Tribe` `68d3b33b-...`, `dude` `71f8f500-...`):** `public.profiles.avatar_url` stores their private Board background URL (`http://127.0.0.1:8000/api/v1/board/assets/file/backgrounds/...`), written prior to Phase 3 `users.py:800` validation. Discovery's `resolve_safe_profile_avatar_url()` (`services/discovery_engine.py:112-178,204`) rejects non-`profile-images` URLs (`None`), whereas `GET /api/users/{id}` and `GET /api/users/profile` return `profiles.avatar_url` verbatim.
  2. **Genuinely `NULL` (`Yagya` `9f18fec6-...`, `balu` `2a76da76-...`, + 26 others):** `profiles.avatar_url IS NULL` and `backend/integrations/local_storage/profile-images/` has `0` files.
- **Canonical Identity (`user_identity_links`):** All 30 local profiles have 1:1 `canonical` active links (`0` alias links); Discovery `owner_ids` resolution works as designed.
- **Portability & Config Findings:**
  - `profiles.avatar_url` (2/2), `board_configs.header_bg_image_url` (2/2), `nutrition_diary.image_url` (40/40), and `stories.image_urls` (9/9) store hardcoded `http://127.0.0.1:8000/...` URLs; `challenges.card_image_key` (8/8) stores portable relative keys (`admin-uploads/...`).
  - `ecs-task-definition.json` and `ecs-task-definition-staging.json` do **not** set `APP_ENV`, and production sets all `HT_MODERATION_*_MEDIA_*_GUARD` flags to `"0"`.
  - `integrations/storage.py:26-28,65-76` caches bucket vars at import time and allows `LOCAL_STORAGE_ENABLED=true` to override `APP_ENV` / S3 buckets; stale `backend/local_storage/` still holds 1 orphaned story file.
  - `POST/DELETE /profile/image` (`routers/users.py:1658,1716`) exists only on `/api/user`, lacks `validate_media_signature()`, uses overwrite key `{user_id}/avatar.{ext}`, deletes stale extensions before upload completes, and skips rollback on DB failure.
  - `services/account_erasure_service.py` deletes DB rows without removing storage objects; `routers/board.py:482` does not validate `ConfigUpdate.header_bg_image_url`; `routers/nutrition.py:209` checks canonical prefix only without `get_linked_user_ids()`.

### Assumptions (Outside Repository)
- Live AWS IAM role policies (`healthtribe-api-*-task-role`), S3 bucket policies/KMS/CORS, and Flutter mobile source were not inspected (not present in workspace).

### Approved Architectural Decisions (No Code/DB/AWS Changes Applied Yet)
1. Store **portable object keys** (`profile-images/{canonical_id}/{uuid}.{ext}`) in `profiles.avatar_url` (reusing Challenges V2 pattern), building full URLs on read via `integrations/storage.py`.
2. Deploy **backward-compatible readers first (Step 1A)** supporting both legacy trusted URLs and relative keys with strict ownership, bucket, and host validation, before **writer format changes (Step 1B)** for safe rollout and rollback.
3. Preserve existing API response contracts and reuse `integrations/storage.py`.
4. Use unique avatar object keys (`{canonical_id}/{uuid4().hex}.{ext}`) with `FOR UPDATE` replacement and post-commit old-object cleanup.
5. Keep `board-assets` strictly private; never allow Board URLs in Discovery or auto-publish Board images.
6. Fail closed on S3/config errors in staging/production — never silently fall back to local storage; set `APP_ENV` in ECS and verify AWS IAM permissions.
7. Track **account-erasure media cleanup** and **private-media security gaps** (prod `HT_MODERATION_*_MEDIA_GUARD`, `board.py` config validation, `nutrition.py` alias check) as mandatory release requirements.

### Documentation & Next Steps
- **Updated Docs:** `backend/docs/architecture/MEDIA_AUDIT.md`, `backend/docs/architecture/MEDIA_FLOW.md`, `backend/docs/architecture/MEDIA_APPROACH.md`, `backend/memory.md`.
- **Phase 1 Implementation Completed (Step 1A + Step 1B, Reader-Before-Writer Safe):**
  - `integrations/storage.py` & `healthtribe_cache/lifecycle.py`: dynamic `first_env()` bucket/base resolution, `is_non_local_env()`, `validate_storage_configuration()` at startup, fail-closed in staging/prod (no silent local fallback).
  - `ecs-task-definition.json` & `ecs-task-definition-staging.json`: added explicit `APP_ENV` (`production` / `staging`).
  - `canonical_identity.py`: added batch `get_linked_user_ids_map()` (1 SQL query, zero N+1).
  - `services/discovery_engine.py`: tightened `resolve_safe_profile_avatar_url()` relative-key UUID/prefix validation; added `normalize_profile_avatar_storage_key()`.
  - `routers/users.py`: Step 1A readers (`map_profile_from_db`, `_suggestion_from_profile`, `get_user_suggestions`, `get_followers`, `get_following`, `update_profile`) normalize legacy URLs & portable keys; Step 1B writers (`POST/DELETE /api/users/profile/image` + `/api/user/profile/image`) enforce `validate_media_signature()`, unique `{canonical_id}/{uuid}.{ext}` keys, `FOR UPDATE` locking, uncertain-commit safety, and post-commit cleanup.
  - `routers/workouts.py`: added `Cache-Control: public, max-age=300` on `/api/v1/media/{bucket}/{path}`.
  - Unified isolated run (`healthtribe_test` + temp `LOCAL_STORAGE_ROOT`): **41/41 PASS** (`29.438s`) across `test_profile_avatar_media` (`8/8`), `test_challenge_card_media` (`5/5`), `test_public_profile_privacy` (`6/6`), `test_following_status_endpoint` (`9/9`), `test_story_media_signature`, `test_discovery_phase3_engine` (`7/7`), `test_discovery_phase3_security_concurrency` (`5/5`), and `test_discovery_phase4_phase5_e2e` (`1/1`) — proving the 3 `healthtribe` failures were pre-existing seeded-DB assertions.
  - Live HTTP `uvicorn :8097` (`healthtribe_test` + temp storage + signed local JWTs): **PASS** (upload -> retrieve w/ `Cache-Control` -> Profile/Discovery parity -> replace -> delete).
  - Git state: `backend/` pre-Phase-1 baseline is `7c8fdb9`; combined Phase 1 commit `b8ee992` (`working`) is pushed to `origin/local-testing`. Split `7c8fdb9..b8ee992` into separate 1A and 1B commits on a release branch before AWS deploy.
- **Targeted Video Inventory & Module-Wise Roadmap:** Documented in `MEDIA_APPROACH.md` & `MEDIA_FLOW.md` (Phase 3 next scope: Stories, Videos, Board, Snapshots on `integrations/storage.py`).
- **Phase 2 Data Hygiene Completed on Primary `healthtribe` (2026-12-03):**
  - Hardened `scripts/maintenance/remediate_invalid_profile_avatars.py` with `--expected-ids` abort guard and `AND avatar_url IS NULL` in `--rollback` (never overwrites subsequently uploaded avatars; tested on `healthtribe_test` `GUARD_TESTS_PASS`).
  - Executed `--apply --backup-file backend\backups\avatar_hygiene_20261203.json --expected-ids 68d3b33b-195e-4c8f-bbea-123148003be6,71f8f500-f235-4382-b093-1935ecd7bb9b` on `healthtribe`: `updated_count=2` (`Health Tribe`, `dude` -> `NULL`), backup saved at `backend\backups\avatar_hygiene_20261203.json`.
  - Post-apply `--dry-run` confirmed `valid_count=0`, `invalid_count=0`.
  - Verified `board_configs.header_bg_image_url`, both `board-assets` `.jpg` files on disk, and Profile/Discovery API parity (`avatar_url=None` for `Health Tribe`, `dude`, `Yagya`, `balu`).
- **Phase 3 Implemented & Verified (2026-12-03 — Stories, Videos, Board, Snapshots on `integrations/storage.py`):**
  - `integrations/storage.py` & `services/moderation_media.py`: added `normalize_private_asset_reference()`, `/api/snapshots/file/` in `extract_object_path()`, and `video/x-msvideo` signature validation.
  - `routers/stories.py` & `services/discovery_engine.py`: unified `_story_media_url`, added `resolve_safe_profile_avatar_url()` in `_profile_map()`, and stored owner-validated portable `story-assets/...` keys in `create_story()`.
  - `routers/admin.py` & `routers/sessions.py`: enforced `validate_media_signature()` on `/api/admin/upload` and normalized `mm_sessions` public media URLs/keys in `_session_row_to_model()`.
  - `routers/board.py`: added `_normalize_board_config()` / `_normalize_board_post()`, `_validate_owned_board_asset_key()` on `PUT /config` & `POST /posts`, `validate_media_signature()` on uploads, portable `board-assets/...` writes, and post-commit cleanup on background replace and `DELETE /posts/{id}`.
  - `routers/snapshots.py`: added `_normalize_snapshot_row()`, owner-validated portable `snapshots/...` writes, and storage cleanup on `DELETE /snapshots/{id}`.
  - Isolated verification (`healthtribe_test` + temp `LOCAL_STORAGE_ROOT`): **29/29 PASS** (`25.796s`) across `test_phase3_media_modules` (`4/4`), `test_profile_avatar_media` (`8/8`), `test_challenge_card_media` (`5/5`), `test_story_media_signature`, `test_discovery_phase3_engine` (`7/7`), `test_discovery_phase3_security_concurrency` (`5/5`).
- **Phase 4 Implemented & Verified (2026-12-03 — Nutrition, Health Documents, Prescriptions, Wellness & Phase 3 Guard Fixes):**
  - `integrations/storage.py`: refactored private route marker stripping in `extract_object_path()` into a single `private_route_markers` map adding `"nutrition-images"` (`/api/nutrition/images/file/`) and `"prescription-attachments"` (`/api/experts/remarks/attachment/file/`).
  - `routers/nutrition.py`: added `_is_safe_object_path()`, `_is_linked_owner_path()` (`get_linked_user_ids`), `_normalize_nutrition_image_url()`, `_to_portable_nutrition_image_ref()`, and post-commit reference-safe `_cleanup_unreferenced_nutrition_image()` (checks `nutrition_diary` and `ai_inferences` via PostgreSQL before deleting); enforced `validate_media_signature()` on food uploads; stored portable `nutrition-images/...` keys in `ai_inferences` and `nutrition_diary` while returning `/api/nutrition/images/file/...` URLs.
  - `routers/health.py` & `repositories/documents.py`: added `has_document_file_reference()`, PDF (`%PDF-`) + `validate_media_signature()` checks on upload, `get_linked_user_ids()` + path-traversal guards across list/download-url/file/create/delete, portable `documents/health-documents/...` storage in `user_documents.file_url`, and reference-safe post-commit cleanup.
  - `routers/experts.py`: added PDF/image signature validation on `upload_expert_remark_attachment`, `get_linked_user_ids()` + traversal checks on `get_remark_attachment`, and portable `prescription-attachments/...` storage in `appointment_remarks.sections._attachment.url` with API URL normalization on read/create.
  - `routers/wellness.py`: fixed `final_db_table` import (was trapped inside module docstring), added PDF/HEIC/image signature checks on `extract`, and switched `admin_delete_wellness` to DB-delete-first + reference-safe post-commit `wellness-uploads` cleanup.
  - `routers/snapshots.py`: fixed `resolve_canonical_user_id` import in `get_snapshot_file` under `HT_MODERATION_SNAPSHOT_MEDIA_GUARD=1` (`from canonical_identity` instead of `auth_deps`).
  - Isolated verification (`healthtribe_test` + temp `LOCAL_STORAGE_ROOT`): **26/26 PASS** (`65.643s`) across `tests.test_phase4_health_media` (`6/6`), `tests.test_klik_your_meal_challenge` (`8/8`), `tests.test_phase3_media_modules` (`4/4`), and `tests.test_profile_avatar_media` (`8/8`).
- **Phase 5 Implemented & Verified (2026-12-03 — Public Catalog & Commercial/Operational Media):**
  - *Confirmed Already Covered (No Duplication):* `challenges.py` (`admin-uploads/...` portable keys, signature check, old-key cleanup), `admin.py` (`validate_media_signature()`, `delete_media`, `clear_session_media`), and `sessions.py` (`public_media_api_url` normalization); `masterclass.py`, `programs.py`, `learnhub_admin.py`, `series.py`, and `events.py` hold no local/S3 storage uploaders.
  - `routers/workouts.py`: enforced `validate_media_signature()` on `POST /api/v1/plans/image`, added `_to_portable_workout_image_ref()` (owner check on `custom-plans/{user_id}/`, portable `media/custom-plans/...` writes in `tf_workout_plans.hero_image_uri`), and normalized `save_custom_plan()` response via `normalize_public_media_reference()`.
  - `routers/tribes.py`: enforced `validate_media_signature()` on `POST /api/tribes/{id}/image`, added `_to_portable_tribe_image_ref()` (cross-tribe ownership check on `tribes/{tribe_id}/`, portable `media/tribes/...` writes in `PATCH /api/tribes/{id}`), and normalized `invite_to_tribe` `avatar_uri` via `resolve_safe_profile_avatar_url()`.
  - `routers/bug_reports.py`: enforced `validate_media_signature()` in `_upload_screenshot` and `_upload_error_page_image`, returned portable `bug-screenshots/{path}` keys from `_upload_screenshot`, and rejected `..`/`\` path traversal in `get_bug_screenshot_file()`. *(Pre-existing DB schema note: `healthtribe_test.bug_reports` uses `screenshots` without `api_endpoint`, whereas `create_bug_report` inserts `api_endpoint` & `screenshot_urls`.)*
  - `routers/wellness.py` & `repositories/wellness.py`: added `insert_wellness_submission()` using native `psycopg2` `text[]` + `Json()` bindings (fixing pre-existing `malformed array literal` on `wellness_submissions.image_paths`), and normalized/validated `image_paths` (stripping `wellness-uploads/` prefix and rejecting `..`/`\`).
  - Isolated verification (`healthtribe_test` + temp `LOCAL_STORAGE_ROOT`): **20/20 PASS** (`11.987s`) across `tests.test_phase5_catalog_media` (`5/5`), `tests.test_challenge_card_media` (`5/5`), `tests.test_phase3_media_modules` (`4/4`), and `tests.test_phase4_health_media` (`6/6`).
- **Phase 6 Implemented & Verified (2026-12-03 — Account Erasure & Media Lifecycle):**
  - *Migrations (Applied to `healthtribe_test` only):* `migrations/sql/20261203_media_erasure_outbox.sql` (`public.media_erasure_outbox` for durable, idempotent cleanup retries) and `migrations/sql/20261203_bug_reports_error_fields.sql` (aligns `bug_reports` with `bug_reports_migration.sql` + `routers/bug_reports.py`).
  - `integrations/storage.py`: added read-only `list_objects(source_bucket, private=..., prefix=...)` for local and S3 (`list_objects_v2` paginator).
  - `services/account_erasure_service.py`: added `board_configs` & `board_profiles` (`DELETE` in `"board"`), pre-delete `_collect_domain_media_refs()` into `media_erasure_outbox` (respecting `retention_holds` and `RETAIN`/`ANONYMIZE` policies, linked identities, and `custom-plans/{uid}/` prefix on `tf_workout_plans`), post-commit `process_pending_media_erasures()` with `FOR UPDATE SKIP LOCKED` + `_is_media_still_referenced()` shared/concurrent-upload protection + durable `failed` retry state, and read-only `find_orphaned_media_objects()` (never bulk-deletes).
  - *Targeted Inspections:* Confirmed no `offers`/`partner` routers exist; `wellness_submissions` is unauthenticated/admin-only (excluded from user erasure); `workout-media`/`media` deletes only user-owned `custom-plans/{uid}/` objects.
  - Isolated verification (`healthtribe_test` + temp `LOCAL_STORAGE_ROOT`): **28/28 PASS** (`25.900s`) across `tests.test_phase6_erasure_lifecycle` (`5/5`), `tests.test_phase5_catalog_media` (`5/5`), `tests.test_phase4_health_media` (`6/6`), `tests.test_phase3_media_modules` (`4/4`), and `tests.test_profile_avatar_media` (`8/8`).
- **Phase 7.2–7.4 Implemented & Verified (2026-12-03 — Real Staging S3 Activation with Local FastAPI & PostgreSQL):**
  - *Phase 7.2 Real S3 API Verification (`healthtribe_test` + `AWS_PROFILE=healthtribe-python` + staging S3 buckets):* `tests.test_phase7_real_s3_api` (**3/3 PASS**, `38.308s`) verified real S3 upload, signed URL redirect (`302`/`307`), `Range: bytes=0-7` -> `206` video playback, replacement, deletion, private guards (`403`/`404`), erasure retry, and `0` unintended local storage writes across Profile, Stories, Board, Snapshots, Nutrition, Health Docs, Prescriptions, Wellness, Workouts, Tribes, and Admin.
  - *Primary `healthtribe` DB Backup & Migrations:* Created & verified `pg_dump -Fc` backup (`backups\healthtribe_pre_phase7_20261203.dump`, `1,834` `pg_restore --list` entries); applied `20261203_media_erasure_outbox.sql` and `20261203_bug_reports_error_fields.sql` idempotently (2 passes OK, `profiles=30`, `bug_reports=0`).
  - *Phase 7.3 Local-to-S3 Migration (`scripts/maintenance/migrate_local_media_to_s3.py`):* `--dry-run` + `--apply` + `--verify` completed with manifest `backups\media_migration_manifest_20261203.json`: `uploaded=46`, `already_in_s3=0`, `conflicts=0`, `db_normalized=65`, `verify=46/46 PASS` (`failed=0`), `missing_files=2` (logged without discarding), `orphan_local_files=3` (preserved), original local files preserved.
  - *Phase 7.4 Active `.env` & Live `uvicorn` S3 Verification:* Configured `.env` (`APP_ENV=local`, `LOCAL_STORAGE_ENABLED=false`, `AWS_PROFILE=healthtribe-python`, `AWS_REGION=ap-south-1`, `MEDIA_S3_BUCKET=healthtribe-media-staging-497119757289`, `PRIVATE_S3_BUCKET=healthtribe-private-staging-497119757289`, preserved `PUBLIC_API_BASE_URL=http://127.0.0.1:8000`). Live `uvicorn` on `:8096` verified `/docs` `200`, migrated Challenge card `307` -> S3 `200` (`27,260` bytes), and `401` on all unauthenticated private media routes.
- **Remaining Operational Tasks:**
  1. For physical mobile device testing on LAN, update `PUBLIC_API_BASE_URL` in `.env` from `http://127.0.0.1:8000` to `http://<PC-LAN-IP>:8000` and bind `uvicorn` to `0.0.0.0:8000`.
  2. Wire periodic `process_pending_media_erasures()` retry scheduling (e.g. cron/worker) for failed S3 deletions, and enable `HT_MODERATION_*_MEDIA_*_GUARD` flags in production ECS after staging parity.

---

## 12. Flutter Profile Avatar Fix & Log Investigation (2026-12-03)

- **Root Causes Identified:**
  1. **Profile Avatar 422 (`PUT/PATCH /api/users-v2/profile`)**: `AuthProvider._uploadProfileAvatar()` (`C:\htt-flutter\frontend\Health-Tribe-App\lib\core\services\auth_provider.dart`) bypassed `UserAliasService` and called `POST /api/snapshots/upload-url` (`200`, S3 `PUT` failed), then fell back to `POST /api/v1/board/config/background` (`200`, returning `/api/v1/board/assets/file/backgrounds/...`), and submitted that private Board URL in `PUT/PATCH /api/users-v2/profile` -> `422` (`"Invalid or unsupported avatar_url; upload via /api/user/profile/image"`).
  2. **Unused/Broken `UserAliasService._sendImageUpload()`**: Sent multipart field `'image'` instead of backend's expected `'file'` (`file: UploadFile = File(...)`) and omitted `MediaType` (`application/octet-stream` -> `400`).
  3. **Board Background 404 (`GET /api/v1/board/assets/file/backgrounds/...`)**: Caused by the same fallback `POST /api/v1/board/config/background`, which overwrote `board_configs.header_bg_image_url` (`68d3b33b-.../5b9dd06e...jpg`) and deleted the previous background (`bbfeb9d0...jpg`) from S3; subsequent requests for the cached old URL failed `authorize_board_asset()` -> `404`.
  4. **Moderation Blocks 503 (`GET /api/moderation/blocks`)**: `routers/moderation.py:24` returns `503` when `HT_MODERATION_B2_API_ENABLED != "1"`. Live `.env` has `HT_MODERATION_B2_API_ENABLED=1` (now returning `401` unauthenticated, not `503`), so the observed `503` came from a stale/unconfigured backend process environment (`load_backend_env()` uses `override=False`).
- **Flutter Changes Applied (`C:\htt-flutter\frontend\Health-Tribe-App`):**
  - `lib/core/services/user_alias_service.dart`: Updated `_sendImageUpload()` to send field `'file'` with magic-byte/extension `MediaType` (`image/jpeg`, `image/png`, `image/webp`) to `POST /api/user/profile/image`.
  - `lib/core/services/auth_provider.dart`: Replaced `_uploadProfileAvatar()` (removed Snapshot/Board fallback) with `UserAliasService.uploadProfileImage()` and `UserAliasService.deleteProfileImage()`, omitted `'avatar_url'` from `PUT/PATCH /api/users-v2/profile`, skipped `_updateProfileRemotely()` when only avatar changed, and added `clearAuthenticatedMediaCache()` + `CachedNetworkImage.evictFromCache(previousAvatarUrl)` + `refreshProfile()`.
  - `lib/homescreen/widgets/editprofilepage.dart`: Added `clearAuthenticatedMediaCache()` on save.
- **Verification Results:**
  - `dart analyze lib/core/services/user_alias_service.dart lib/core/services/auth_provider.dart lib/homescreen/widgets/editprofilepage.dart`: **PASS** (`No issues found!`).
  - Backend isolated tests (`test_profile_avatar_media`, `test_phase3_media_modules`, `healthtribe_test`, `LOCAL_STORAGE_ENABLED=true`): **12/12 PASS** (`14.791s`).
  - Backend real staging S3 tests (`tests.test_phase7_real_s3_api`, `HT_RUN_REAL_S3_TESTS=1`, `healthtribe_test`): **3/3 PASS** (`40.897s`).
  - Physical Android device test: **BLOCKED** — `adb devices` showed no attached device, and `flutter pub get`/Android build requires Windows Developer Mode for plugin symlinks.


---

## 13. Running Challenges — Phase 1: Running Integrity (2026-12-15)

- **Backup & Migration (Local `healthtribe` DB):**
  - Backup created & verified: `backend/backups/healthtribe_pre_running_p1_20261215.dump` (`1,310,571` bytes, `2,279` `pg_restore --list` entries).
  - Applied `backend/migrations/sql/20261215_01_running_replay_and_overlap.sql` twice (`ON_ERROR_STOP=1`, idempotent): added `running_sessions.route_fingerprint`, partial unique index `uq_running_user_route_fingerprint`, and partial overlap index `idx_running_sessions_user_accepted_window`. Legacy `running_sessions` rows (`9` rows) preserved intact.
- **Completed Work:**
  - `services/gps_validator.py`: Removed anchor-reset bypass on `LOW_GPS_ACCURACY` and `UNREALISTIC_SPEED`; added server-derived `route_breaks` markers (`SEGMENT_CHANGE`, `GPS_GAP`, `TELEPORT_GAP`), `gap_breaks`/`segment_breaks`/`teleport_breaks`/`max_gap_seconds` in `validation_details`, full-session `REJECTED` (`distance_metres = 0`) on `TELEPORT_GAP` (`> 10 m/s` across `> 30s` gap), and deterministic `route_fingerprint` (SHA-256 of accepted points' rounded lat/lon, relative time, and `segment_index`).
  - `repositories/running.py` & `services/running_service.py`: Added per-user `pg_advisory_xact_lock` (`_lock_user_running_scope`) across `create_session`, `complete_session`, and `abort_session`; enforced `[started_at, ended_at]` overlap rejection (`409 RunningSessionConflictError`, allowing exact back-to-back runs) and `route_fingerprint` replay rejection (`409`) while preserving idempotent `(user_id, client_session_id, submission_hash)` retries.
- **Files Changed/Created:**
  - `backend/migrations/sql/20261215_01_running_replay_and_overlap.sql` (created)
  - `backend/services/gps_validator.py` (modified)
  - `backend/repositories/running.py` (modified)
  - `backend/services/running_service.py` (modified)
  - `backend/tests/test_running_integrity.py` (created; synthetic `auth.users` teardown verified)
  - `backend/memory.md` (updated)
- **Test Evidence (After Final Edits, Local `healthtribe` DB):**
  - `.\.venv\Scripts\python.exe -m unittest tests.test_running_integrity -v`: **4/4 PASS** (`2.590s`) — idempotency & payload conflict, timestamp-shifted replay block + genuine repeated-route acceptance, `/start` + partial + concurrent overlap rejection + back-to-back acceptance, anchor-reset prevention + `GPS_GAP`/`SEGMENT_CHANGE`/`TELEPORT_GAP` + abort lock; `0` leftover synthetic rows.
  - `.\.venv\Scripts\python.exe -m unittest tests.test_step_challenges tests.test_klik_your_meal_challenge -v`: **16/16 PASS** (`140.695s`) — zero Steps or Klik Meal regressions.
- **Blockers:** None.
- **Next Task:** Phase 2 — Add `RUNNING_DISTANCE` source to UCGE, durable automatic challenge sync with retry/idempotency, and keep reward-bearing running publication blocked until verified.


---

## 14. Running Challenges — Phase 2: UCGE `RUNNING_DISTANCE` & Durable Auto-Sync (2026-12-15)

- **Backup & Migration (Local `healthtribe` DB):**
  - Phase 1 HTTP smoke (`TestClient(app)`): `PHASE1_HTTP_SMOKE_PASS` (`/start`, `/complete`, idempotent retry, replay `409`, overlap `409`, `/history`, `/{id}`, `/{id}/abort`).
  - Backup created & verified: `backend/backups/healthtribe_pre_running_p2_20261215.dump` (`1,315,141` bytes, `2,281` `pg_restore --list` entries).
  - Applied `backend/migrations/sql/20261215_02_ucge_running_distance_sync.sql` twice (`ON_ERROR_STOP=1`, idempotent): added `'RUNNING_DISTANCE'` to `challenge_activities_source_type_check` and added `challenge_sync_status`, `challenge_sync_attempts`, `challenge_sync_last_error`, `challenge_synced_at`, check constraints, and `idx_running_sessions_pending_challenge_sync` on `public.running_sessions`.
- **Completed Work:**
  - `services/activity_adapters.py`: Added `RUNNING_DISTANCE` (`SUM` aggregation, `AUTO_VERIFIED`, `publishable=True`, `supports_reversal=False`) to `ACTIVITY_SOURCE_REGISTRY` and implemented `reconcile_running_session_challenges()` crediting validated `distance_metres` (`COMPLETED` + `ACCEPTED` + `distance_metres > 0`) via `_reconcile_verified_event_across_challenges` with `source_reference_id = f"run:{session_id}"`.
  - `routers/challenges.py` & `repositories/challenges.py`: Added `RUNNING_DISTANCE` to `AdminChallengeActivity.source_type`, enabled `IN_PROGRESS` status for partial `RUNNING_DISTANCE` progress, wired non-blocking `recover_pending_running_challenges` into `join_official_challenge`, `get_official_challenge_progress`, and `list_official_challenge_enrollments`, and blocked publishing reward-bearing `RUNNING_DISTANCE` challenges in both `_validate_admin_publish_definition` and `publish_official_challenge` until reward verification is complete.
  - `repositories/running.py` & `services/running_service.py`: Added `update_challenge_sync_status`, `list_pending_challenge_sync_sessions`, `sync_running_session_to_challenges` (2-attempt retry, persists `SYNCED`/`FAILED`), and `recover_pending_running_challenges`; wired automatic post-commit sync in `complete_running_session` for `ACCEPTED` runs only (zero credit for `REJECTED` or `ABORTED`).
- **Files Changed/Created:**
  - `backend/migrations/sql/20261215_02_ucge_running_distance_sync.sql` (created)
  - `backend/services/activity_adapters.py` (modified)
  - `backend/routers/challenges.py` (modified)
  - `backend/repositories/challenges.py` (modified)
  - `backend/repositories/running.py` (modified)
  - `backend/services/running_service.py` (modified)
  - `backend/tests/test_running_ucge_sync.py` (created; synthetic cleanup verified)
  - `backend/memory.md` (updated)
- **Test Evidence (After Final Edits, Local `healthtribe` DB):**
  - `.\.venv\Scripts\python.exe -m unittest tests.test_running_integrity tests.test_running_ucge_sync -v`: **8/8 PASS** (`18.643s`) — admin `SUM`-only validation, reward-bearing publish block (`422`), auto-credit in metres + `IN_PROGRESS` -> `COMPLETED` + idempotent retry, durable `FAILED` -> `SYNCED` read-through recovery, `0` credit for `REJECTED`/`ABORTED`, pinned `v1` config preserved; `0` leftover synthetic rows.
  - `.\.venv\Scripts\python.exe -m unittest tests.test_step_challenges tests.test_klik_your_meal_challenge -v`: **16/16 PASS** (`145.845s`) — zero Steps or Klik Meal regressions.
- **Blockers:** None.
- **Next Task:** Phase 3 — Daily distance, cumulative distance, consistency/streak rules, combined-activity rules, and dynamic Admin running challenge configuration (keeping reward-bearing running publish blocked until Phase 4).


---

## 15. Running Challenges — Phase 3: Rules, Multi-Challenge, Combined Activities & Dynamic Admin Config (2026-12-15)

- **Backup (Local `healthtribe` DB):**
  - Created & verified: `backend/backups/healthtribe_pre_running_p3_20261215.dump` (`1,339,386` bytes, `2,282` `pg_restore --list` entries). No new SQL migration required.
- **Completed Work:**
  - `services/admin_challenge_service.py`: Added `"RUNNING_DISTANCE": "RUNNING"` to `experience_hints`, set `"gps_running_publishable": True`, and added `"running_rewards_publishable": False` in `get_admin_config_schema()` (keeping reward-bearing running publication blocked).
  - `repositories/challenges.py`: Updated `official_experience()` to emit `"RUNNING"` when `sources == {"RUNNING_DISTANCE"}` (preserving `"MEAL"`, `"STEPS"`, and `"STANDARD"` for combined challenges).
  - `schemas/discovery.py`: Added `"RUNNING_DISTANCE"` to `_ACTIVITY_SOURCE_TYPES`.
  - `tests/test_running_ucge_sync.py`: Closed Phase 2 test gaps — rejected/aborted runs strictly after enrollment give `0` credit, accepted run after V2 draft evaluates against pinned V1, and `test_05` verifies atomic multi-challenge partial-failure rollback + concurrent 2-thread retry (`1` log per challenge, `SYNCED`).
  - `tests/test_running_ucge_rules.py`: Added 4 integration tests covering dynamic Admin config schema/validate/preview, daily/cumulative (`CHALLENGE` period)/consistency (`PERIOD_COUNT`)/streak (`STREAK`) rules, multiple simultaneous joined challenges + combined `ALL(RUNNING_DISTANCE + STEP_COUNT + NUTRITION_DIARY)`, and `Asia/Kolkata` timezone/IST-midnight/pre-enrollment/post-window boundaries.
- **Files Changed/Created:**
  - `backend/services/admin_challenge_service.py` (modified)
  - `backend/repositories/challenges.py` (modified)
  - `backend/schemas/discovery.py` (modified)
  - `backend/tests/test_running_ucge_sync.py` (modified)
  - `backend/tests/test_running_ucge_rules.py` (created; synthetic cleanup verified)
  - `backend/memory.md` (updated)
- **Test Evidence (After Final Edits, Local `healthtribe` DB):**
  - `.\.venv\Scripts\python.exe -m unittest tests.test_running_integrity tests.test_running_ucge_sync tests.test_running_ucge_rules -v`: **13/13 PASS** (`42.114s`); `0` leftover synthetic rows.
  - `.\.venv\Scripts\python.exe -m unittest tests.test_step_challenges tests.test_klik_your_meal_challenge -v`: **16/16 PASS** (`201.423s`) — zero Steps or Klik Meal regressions.
- **Blockers:** None.
- **Next Task:** Phase 4 — Existing leaderboard, achievements, coins, XP, and reward integration (and unblocking reward-bearing running publication only after verification).


---

## 16. Running Challenges — Phase 4: Leaderboards, Achievements, Rewards, XP & Background Recovery (2026-12-15)

- **Backup (Local `healthtribe` DB):**
  - Created & verified: `backend/backups/healthtribe_pre_running_p4_20261215.dump` (`1,350,244` bytes, `2,282` `pg_restore --list` entries). No new SQL migration required.
- **Completed Work:**
  - `services/achievement_engine.py`: Added authoritative `public.running_sessions` (`COMPLETED` + `ACCEPTED` + `distance_metres > 0`) aggregation to `_load_user_metrics`, enabling automatic `RUNNING_DISTANCE` achievement unlocking (with dynamic Gold/Silver coins, XP, and rank progression) for both standalone and challenge runs.
  - `repositories/running.py`, `services/running_service.py`, & `workers/official_challenge_lifecycle_worker.py`: Added `list_global_pending_challenge_sync_sessions` and `process_pending_running_challenge_syncs` and wired them into `reconcile_official_challenge_lifecycles()` before expiry/lifecycle transitions so failed/pending running syncs heal automatically in the background without user API calls.
  - Existing UCGE leaderboard (`CUSTOM_ACTIVITY` + `source_type="RUNNING_DISTANCE"`), reward engine (`JOIN`/`DAILY_COMPLETION`/etc. triggers, pinned `silver_per_gold_snapshot`, wallet ledger `balance_before`/`balance_after`, XP/rank progression), and audited admin `REVERSE_REWARD_CLAIM` verified end-to-end. Reward-bearing `RUNNING_DISTANCE` publication remains blocked (`422`) until Phase 5.
- **Files Changed/Created:**
  - `backend/services/achievement_engine.py` (modified)
  - `backend/repositories/running.py` (modified)
  - `backend/services/running_service.py` (modified)
  - `backend/workers/official_challenge_lifecycle_worker.py` (modified)
  - `backend/tests/test_running_ucge_rewards.py` (created; FK-safe synthetic cleanup verified)
  - `backend/memory.md` (updated)
- **Test Evidence (After Final Edits, Local `healthtribe` DB):**
  - `.\.venv\Scripts\python.exe -m unittest tests.test_running_integrity tests.test_running_ucge_sync tests.test_running_ucge_rules tests.test_running_ucge_rewards -v`: **17/17 PASS** (`58.279s`) — leaderboard ranking in metres, standalone achievement auto-unlock + coins/XP/rank history, reward-bearing publish block (`422`) + end-to-end `JOIN`/`DAILY_COMPLETION` disbursement + concurrent 2-thread retry idempotency + pinned currency ratio + audited `REVERSE_REWARD_CLAIM` reversal, and background lifecycle worker recovery (`FAILED` -> `SYNCED`); `0` leftover synthetic rows.
  - `.\.venv\Scripts\python.exe -m unittest tests.test_step_challenges tests.test_klik_your_meal_challenge -v`: **16/16 PASS** (`150.164s`) — zero Steps or Klik Meal regressions.
- **Blockers:** None.
- **Next Task:** Phase 5 — Final Running E2E verification, Steps & Klik Meal full regression, and (only upon approval & full verification) unblocking reward-bearing `RUNNING_DISTANCE` publication.


---

## 17. Running Challenges — Phase 5: Invalidation, Spent-Reward Clawback, Reward Gates & Release Readiness (2026-12-15)

- **Backup (Local `healthtribe` DB):**
  - Created & verified: `backend/backups/healthtribe_pre_running_p5_20261215.dump` (`1,353,961` bytes, `2,282` `pg_restore --list` entries). No new SQL migration required.
- **Completed Work:**
  - `services/activity_adapters.py`: Added `is_running_rewards_enabled()` (defaults `False`; local-only test gate requires `HT_ALLOW_RUNNING_REWARDS_LOCAL_TEST=1` AND `APP_ENV=local`), enabled `supports_reversal=True` for `RUNNING_DISTANCE`, fixed latent `evidence` NameError in `_revoke_verified_event_across_challenges`, and added `revoke_running_session_challenges()`.
  - `routers/challenges.py`, `repositories/challenges.py`, `services/admin_challenge_service.py`, & `services/achievement_engine.py`: Guarded all reward-bearing `RUNNING_DISTANCE` paths (challenge publication + reward-bearing achievements + defense-in-depth evaluation) behind `is_running_rewards_enabled()`, keeping default reward publication blocked (`422`) while non-reward running challenges and 0-reward badge achievements remain allowed.
  - `repositories/running.py`, `services/running_service.py`, & `routers/running.py`: Added audited admin invalidation (`POST /api/v1/activity/running/admin/sessions/{session_id}/invalidate`) which marks the session `REJECTED` + `challenge_sync_status='SYNCED'` (preventing re-crediting by sync/recovery/reconcile), revokes downstream `REVERSE`-policy challenge logs/rewards/achievements, and logs audit records in `running_sessions.metadata` and `admin_challenge_audit_log`.
- **Files Changed/Created:**
  - `backend/services/activity_adapters.py` (modified)
  - `backend/routers/challenges.py` (modified)
  - `backend/repositories/challenges.py` (modified)
  - `backend/services/admin_challenge_service.py` (modified)
  - `backend/services/achievement_engine.py` (modified)
  - `backend/repositories/running.py` (modified)
  - `backend/services/running_service.py` (modified)
  - `backend/routers/running.py` (modified)
  - `backend/tests/test_running_ucge_rewards.py` (modified — uses local-only gate via real Admin HTTP `/publish`, zero direct SQL activation)
  - `backend/tests/test_running_phase5_e2e.py` (created)
  - `backend/memory.md` (updated)
- **Test Evidence (After Final Edits, Local `healthtribe` DB):**
  - `tests.test_running_integrity` + `tests.test_running_ucge_sync` + `tests.test_running_ucge_rules` + `tests.test_running_ucge_rewards` + `tests.test_running_phase5_e2e`: **20/20 PASS** (`67.783s`) — default reward blocks (challenges + achievements + non-local `APP_ENV`), real Admin HTTP publish-to-reward E2E (`JOIN`, `DAILY_COMPLETION`, `TOTAL_COMPLETED_DAYS` milestone, `REVERSE` achievement), spent-reward clamping + `outstanding_recovery_silver` clawback + XP/rank downgrade, zero re-crediting after invalidation, `AT_LEAST` rules, `HIDDEN` leaderboard privacy, midnight-crossing IST run, standalone `run_lifecycle_worker_loop` recovery, and legacy `running_sessions` row count preserved (`0` leftover synthetic rows).
  - Live `uvicorn` HTTP (`127.0.0.1:8097`, real `local_auth.issue_local_tokens` JWT): **PASS** (`LIVE_HTTP_UVICORN_8097_PASS` — `401` unauth, `200` `/start`, `/complete` `ACCEPTED`/`SYNCED`, `/history`, `/{sid}`, `409` replay; clean teardown).
  - `tests.test_step_challenges` + `tests.test_klik_your_meal_challenge`: **16/16 PASS** (`150.510s`) — zero Steps or Klik Meal regressions.
- **Blockers / Release Readiness:**
  - **Non-reward Running Challenges & Core Running APIs:** **READY** (all 5 phases verified on local `healthtribe`, zero regressions).
  - **Reward-bearing Running Challenges & Achievements:** **INTENTIONALLY BLOCKED BY DEFAULT** (`HT_ALLOW_RUNNING_REWARDS_LOCAL_TEST` unset; `APP_ENV != local` always blocked). Ready to ungate only when product explicitly approves live reward publication and schedules `workers/official_challenge_lifecycle_worker.py` in production.


---

## 18. Running Challenges — Phase 5A: Final Security Closure (2026-12-15)

- **Backup (Local `healthtribe` DB):**
  - Created & verified: `backend/backups/healthtribe_pre_running_p5a_20261215.dump` (`1,360,127` bytes, `2,282` `pg_restore --list` entries). No new SQL migration required.
- **Confirmed Gaps Fixed:**
  1. **Invalidated GPS Replay (`repositories/running.py`):** Extended `complete_session` replay check to match `(validation_status = 'ACCEPTED' OR validation_details ? 'invalidated_at') AND route_fingerprint = %s`, blocking re-submission of admin-invalidated GPS traces under a new `client_session_id` (`409`).
  2. **Reward Issuance After Gate Disablement (`services/reward_engine.py`):** Added runtime gate enforcement in `sync_participant_rewards` (querying `challenge_activities` for active `RUNNING_DISTANCE` when `not is_running_rewards_enabled()`) to block all new coin/XP issuance (`JOIN`, `DAILY_COMPLETION`, `CHALLENGE_COMPLETION`, etc.) after gate disablement while preserving `REVERSE` claim reversal when an admin invalidates a run.
- **Files Changed:**
  - `backend/repositories/running.py` (modified)
  - `backend/services/reward_engine.py` (modified)
  - `backend/tests/test_running_ucge_rewards.py` (modified — scoped local gate across `join` + `complete` in `test_03`)
  - `backend/tests/test_running_phase5_e2e.py` (modified — added `test_04_phase5a_security_closure`)
  - `backend/memory.md` (updated)
- **Test Evidence (After Final Edits, Local `healthtribe` DB):**
  - `tests.test_running_integrity` + `tests.test_running_ucge_sync` + `tests.test_running_ucge_rules` + `tests.test_running_ucge_rewards` + `tests.test_running_phase5_e2e`: **21/21 PASS** (`73.949s`) — verified non-admin invalidation blocked (`401` unauth, `403` non-admin), invalidated GPS replay blocked (`409`), zero reward issuance after gate disablement, exact coin (`100 -> 25`) & XP (`100 -> 10`) reversal + immediate leaderboard removal, `ANY(RUNNING_DISTANCE, STEP_COUNT)` rule, and `CHALLENGE_COMPLETION` reward; `0` leftover synthetic rows.
  - `tests.test_step_challenges` + `tests.test_klik_your_meal_challenge`: **16/16 PASS** (`155.068s`) — zero regressions.
- **Backend Readiness:**
  - **Backend Running Engine & Non-Reward Challenges:** **READY** (Phases 1–5A closed, `21/21` Running + `16/16` Steps/Meal + live `uvicorn` HTTP PASS).
  - **Live Reward-Bearing Running Challenges & Achievements:** **BLOCKED BY DEFAULT** at both publish/config and runtime issuance layers until explicit product go-ahead and scheduled `workers/official_challenge_lifecycle_worker.py` deployment.


---

## 19. Running Challenges — Phase 6: `aws_frontend/learn-hub` UCGE Admin Integration (2026-12-15)

- **Audit Findings (`aws_frontend/learn-hub/src/components/admin/ucge`):**
  - `ChallengeFormDialog.tsx` already loaded `activity_sources` dynamically from `GET /api/challenges-v2/admin/config-schema` / `activity-sources`, but lacked `m | km` conversion helpers (locking canonical wire units to `metres` + `SUM`), `RUNNING_DISTANCE` reward-publication restriction warnings, and `running_rewards_publishable` typing.
  - `ChallengeDetailDialog.tsx` lacked `Publish` button blocking/warning for reward-bearing `RUNNING_DISTANCE` drafts when `running_rewards_publishable === false`, simulation `m/km` hints, and audited running session invalidation controls.
  - `RuleAstBuilder.tsx`, `LeaderboardsManager.tsx`, and `AchievementsManager.tsx` omitted `"RUNNING_DISTANCE"` from achievement/custom-activity source lists, lacked `Running Metres` achievement preview input, and lacked UI-side `Save` gating for reward-bearing `RUNNING_DISTANCE` achievements.
- **Completed Work (Zero Backend Changes — Live Rewards Kept Blocked):**
  - `src/services/ucge-types.ts` & `src/services/challenges.ts`: Added `experience_hints`, `gps_running_publishable`, and `running_rewards_publishable` to `AdminConfigSchema` and added `challengesService.invalidateRunningSession(sessionId, { reason })` (`POST /api/v1/activity/running/admin/sessions/{id}/invalidate`).
  - `src/components/admin/ucge/ChallengeFormDialog.tsx`: Added `kmToMetres` / `metresToKm` helpers and an inline `m | km` toggle for `RUNNING_DISTANCE` activities (always storing/submitting canonical `metres` and `SUM` aggregation), plus a reward-tab restriction banner when `running_rewards_publishable === false`.
  - `src/components/admin/ucge/OfficialChallengesTab.tsx` & `ChallengeDetailDialog.tsx`: Wired `runningRewardsPublishable` to disable `Publish` (with warning alert) on reward-bearing `RUNNING_DISTANCE` drafts while live rewards are blocked; added `(m)` / `(km)` simulation labels; added audited **Running Session Invalidation** controls + confirmation dialog in the Participants tab.
  - `src/components/admin/ucge/RuleAstBuilder.tsx`, `LeaderboardsManager.tsx`, & `AchievementsManager.tsx`: Added `"RUNNING_DISTANCE"` to `ACHIEVEMENT_SOURCE_TYPES` and `CUSTOM_ACTIVITY_SOURCES`, added `astReferencesSource()`, displayed `CUSTOM_ACTIVITY (RUNNING_DISTANCE)` in leaderboard rows, added `Running Metres` to achievement preview, and disabled `Save` (with alert) on reward-bearing `RUNNING_DISTANCE` achievements when `running_rewards_publishable === false`.
- **Files Changed (`aws_frontend/learn-hub`):**
  - `src/services/ucge-types.ts`
  - `src/services/challenges.ts`
  - `src/components/admin/ucge/RuleAstBuilder.tsx`
  - `src/components/admin/ucge/ChallengeFormDialog.tsx`
  - `src/components/admin/ucge/OfficialChallengesTab.tsx`
  - `src/components/admin/ucge/ChallengeDetailDialog.tsx`
  - `src/components/admin/ucge/LeaderboardsManager.tsx`
  - `src/components/admin/ucge/AchievementsManager.tsx`
  - `src/test/ucge-admin.test.tsx`
  - `backend/memory.md`
- **Test Evidence:**
  - `npx tsc --noEmit`: **PASS** (`0` errors).
  - `npm run test -- --run src/test/ucge-admin.test.tsx`: **31/31 PASS** (`3.28s`, including new `RUNNING_DISTANCE` m/km conversion, reward publish guard, achievements guard, leaderboard display, and session invalidation tests).
  - `npm run build`: **PASS** (`vite build` succeeded in `18.58s`).
- **Blockers:** None. Live reward-bearing `RUNNING_DISTANCE` publication remains blocked by default across both backend and Admin UI.
- **Next Task:** Flutter running challenge integration (pending approval).


## 20. Flutter Running Challenge integration audit (2026-12-15)

Read-only source and evidence review of `C:/aws_Local_testing/Health-Tribe-App` (`aws-production-migration` at `9aeb192`) and `C:/aws_Local_testing/backend` (`local-testing` at `7f01f78`). Both working trees and indexes were clean at baseline, including untracked files. This entry is the sole edit. Flutter's root challenge memories and `docs/app_upgrade/migration_memory.md` describe earlier stages. The December 13 disabled-ingestion notes and Phase 1 contract report predate the enabled uploader, backend abort and UCGE reconciliation.

Flutter files below are relative to `lib/features/challenges/` unless specified.

| Feature | Status | Evidence and remaining gap |
|---|---|---|
| Local Run Your Way screens/navigation | COMPLETE | `presentation/screens/challenge_experience.dart`, `run_challenge_page.dart` and `run_tracking_page.dart` implement the local promotion, readiness/permission, privacy zones, tracking, draft recovery, history, review and sharing. Existing widget/notification paths live in `lib/core/services/`. Preserve this UI and journey. |
| Official running discovery, enrollment and GPS navigation | INCORRECT | `providers/discover_challenges_provider.dart` filters running cards and `services/official_challenges_service.dart` blocks join. Both match source aliases, so mixed `STANDARD` challenges containing `RUNNING_DISTANCE` are also blocked when source metadata is present. `challenge_experience.dart` sends only the local promotion to the GPS journey. |
| Official running config | INCORRECT | `domain/models/official_challenge_overview.dart` reads `experience_hint` and source types, but `OfficialRunConfig.parse` requires proposal fields `target_distance`, `target_unit`, `aggregation_type` and `completion_rules`. Backend `repositories/challenges.py::official_experience` and `routers/challenges.py` emit `config_version_id`, `activity_source_types`, `RUNNING` for running-only, `STANDARD` for mixed sources, and optional `goal_value`/`goal_unit` for a single activity. Official progress supplies per-activity target, achieved value, unit and aggregation. |
| GPS and session lifecycle | COMPLETE | `services/run_tracker.dart`, `services/run_challenge_store.dart` and `run_tracking_page.dart` cover filtered GPS, segmented routes, monotonic active time, pause/resume/finish, loss handling, checkpoints and interrupted-draft recovery. Device reliability is tracked below. |
| Core ingestion API | COMPLETE | `services/running_repository.dart` matches authenticated `POST /start`, `POST /complete`, `GET /history` and nested `GET /{session_id}` under `/api/v1/activity/running` for upload and receipt reconciliation. See backend `routers/running.py`, `schemas/running.py`, `services/running_service.py` and `services/gps_validator.py`. The wire payload uses a stable client UUID, UTC timestamps, paused seconds and sequenced/segmented points. |
| Server history/details and abort | PARTIAL | History/detail support receipt reconciliation. The Running history UI reads local history and the detail parser discards server `points`. The backend exposes `POST /{session_id}/abort` for active server sessions and Flutter has no caller. Local discard is already present and ordinary recording starts server-side only at upload. |
| Offline persistence and retry | COMPLETE | `services/run_challenge_store.dart`, `services/running_repository.dart` and `providers/running_sync_coordinator.dart` implement account-scoped Hive, history recovery, automatic auth/resume/reconnect/finish triggers, backoff and manual retry, 409 detail/history reconciliation and pending-validation polling. Current contract bounds are 2–20,000 points, 7-day backdate and 12-hour elapsed duration. Unsupported uploads stay local. |
| Account isolation | COMPLETE | Store/queue ownership, coordinator epoch checks and in-flight cancellation of stale logical ownership are wired through `lib/features/auth/domain/auth_controller.dart`, `lib/core/network/auth_interceptor.dart` and `lib/core/storage/token_vault.dart`. Existing tests cover account switches, same-account re-login and token-refresh rejection. |
| Official challenge credit and progress refresh | INCORRECT | In `services/running_repository.dart`, `COMPLETED + ACCEPTED` marks the local queue synced even when `challenge_sync_status` is `PENDING` or `FAILED`. The coordinator does not track later credit or invalidation or trigger official progress refresh. Backend `services/running_service.py`, `services/activity_adapters.py` and `workers/official_challenge_lifecycle_worker.py` handle attribution and recovery. The existing `providers/official_challenges_provider.dart::refreshAfterActivitySync` is reusable for official progress/rewards. Use backend credit and metres as authoritative. |
| Official running leaderboard | MISSING | Flutter has existing social ranking surfaces. No running consumer for `GET /api/leaderboards/challenge/{challenge_id}` was found. Backend route is in `routers/leaderboards.py`. |
| Wallet and XP/rank refresh | MISSING | Running upload/credit does not refresh wallet or XP/rank. Existing Flutter surfaces include `lib/features/rewards/providers/wallet_provider.dart` and `club_progress_controller.dart` in the same directory. Backend reward issuance remains gated by default and enabled only for explicitly configured local tests. |
| OS permissions and background tracking | PARTIAL | `run_tracker.dart`, the permission flow in `run_challenge_page.dart`, `android/app/src/main/AndroidManifest.xml` and `ios/Runner/Info.plist` cover precise-location gating/settings, Android foreground location and iOS location background mode. Screen-lock/offline accuracy, battery, permission transitions and process-exit recovery still need physical verification. The checked-in matrix records 0/12 on each OS. |
| Existing tests and integration evidence | PARTIAL | Flutter includes `test/run_challenge_test.dart`, six `test/running_*_test.dart` suites and shared auth/session/widget suites. `docs/app_upgrade/45_running_step_2a1_completion_report.md` records 75 targeted passes and an Android debug build, with 118/130 scenarios fully automated. Backend Phases 5A/6 above record local suite results. Current Flutter fixtures do not verify end-to-end official Running discovery/join, accepted-to-credited refresh, leaderboard, wallet/XP or invalidation. This audit did not rerun tests, build, connect to a backend/device, or recheck Figma live. |


---

## 21. Running Challenges — Phase 6A: Backend-to-Flutter Technical Handover (2026-12-15)

- **Documentation Created:** `backend/docs/RUNNING_FLUTTER_API_HANDOVER.md` (documentation-only; zero backend, Flutter, or DB changes).
- **Contents Verified Against Source & Test Evidence:**
  - Actual endpoints, HTTP methods, and canonical JWT auth across `/api/v1/activity/running/*`, `/api/challenges-v2/official/*`, `/api/leaderboards/*`, `/api/achievements/*`, `/api/wallet/*`, and `/api/xp/*`.
  - Request/response JSON fixtures, field types, bounds (`2..20,000` points, `7d` backdate, `12h` max duration), `experience_hint` (`"RUNNING"` vs `"STANDARD"`), validation/sync states (`challenge_sync_status`), daily/cumulative/IST-midnight/streak contracts, offline retry/idempotency/`409` handling, audited invalidation/reversal, reward gates (`is_running_rewards_enabled() = False` by default), unverified membership/sponsorship capabilities, and the reward-free 5 KM challenge acceptance scenario.
- **Blockers:** None.
- **Next Task:** Flutter running challenge integration (when approved).

## 22. Running Challenges — Phase 6B: Flutter API contract fixtures (2026-12-15)

- Added `docs/running_flutter_contract/CONTRACT_REFERENCE.md`, `FIXTURE_INDEX.md` and 21 synthetic JSON files covering all 20 requested scenarios plus supplemental versioning, invalidation, wallet and XP reads. Reviewed the complete Flutter developer request, current source and existing Running tests.
- DB-free verification passed for 80 routed exchanges, 30 Pydantic model checks, 20 HTTP exception/validation checks, two GPS route calculations, seven progress payloads using the real repository with synthetic rows, and three late-upload attribution boundaries. Existing database-backed pinning, multiple-attribution and recovery coverage was inspected and not rerun.
- Confirmed latest discovery versus pinned enrolled config/rules. A late upload can receive credit while the official challenge remains ongoing, published and unwithdrawn and the participant remains active or completed. An ended eligibility window uses the recorded run end; terminal or withdrawn state can still block credit for an in-window run. Archived-only is not checked by the attribution selector. One accepted run can credit multiple eligible pinned Running activities and `SYNCED` also covers zero-attribution outcomes.
- Contract gaps: no asynchronous completed-but-validation-pending flow, per-run credited challenge list, machine-readable conflict subtype, session-level rejection reason, separate banner/cumulative-metres/final-result payload, or Running-specific target unit enforcement. Progress lacks the root goal pair and overview lacks an activities list. Handled domain errors use the application error envelope; request validation uses FastAPI detail arrays.
- Documentation and synthetic fixtures only. No Flutter, backend application code, database, endpoints, deployment or financial reward configuration changed.


## 23. T01 Official Challenge E2E (2026-12-15)

**Result:** 29 PASS, 2 FAIL. Tested the existing UCGE Admin UI in Chrome with real loopback HTTP requests (frontend `127.0.0.1:18792`, FastAPI `127.0.0.1:18791`) and verified the PostgreSQL rows directly. Backend `local-testing` at `4a9d98b`, frontend at `e89c5b3`. Three disposable canonical users used signed local sessions. The test challenge used seven days, 10,000 steps per day, `Asia/Kolkata`, an explicit 7-day `STREAK` rule and zero rewards.

**Backup before writes:** Confirmed `current_database() = healthtribe`, server `127.0.0.1:5432`, and the challenge version schema. Created `healthtribe-pre-T01.dump` under the T01 Codex workspace's `work/` directory. Custom archive size 1,382,199 bytes. `pg_restore --list` returned 2,282 lines and a full read to `NUL` succeeded. SHA-256 `D98AF0E7921A96CD57986938FFFBAA48426AAAEEE6F83CC1549A02B7FF65F978`.

| Test ID | Expected | Actual | HTTP | Result | Defect |
|---|---|---|---|---|---|
| T01-01 | Admin UI validates the unsaved config | Valid, zero estimated issuance | 200 | PASS | |
| T01-02 | UI saves the specified draft | Draft displayed with seven days, 10,000 steps, IST, 7-day STREAK and zero rewards | 201 | PASS | |
| T01-03 | Draft title edit and target persist after reload | Reopened edit form showed the edited title and 10,000 target | 200 / 200 | PASS | |
| T01-03b | Admin list shows the saved draft title after reload | List still showed the original title | 200 | FAIL | T01-D01 |
| T01-04 | UI validates the saved draft | Saved config valid | 200 | PASS | |
| T01-05 | UI runs and displays a reward-free simulation | One qualifying day, zero silver and XP, preview-only | 200 | PASS | |
| T01-06 | UI publishes v1 | Published v1 with a timestamp | 200 | PASS | |
| T01-07 | Draft absent from discovery and unavailable to join | Draft absent and join rejected | 200 / 404 | PASS | |
| T01-08 | Anonymous admin validation denied | Missing auth rejected | 401 | PASS | |
| T01-09 | Non-admin validation denied | Admin role required | 403 | PASS | |
| T01-10 | Validate and create both reject invalid IANA timezone | Validate returned `valid: true` for `Asia/Unavailable`. Create rejected the same timezone | 200 / 422 | FAIL | T01-D02 |
| T01-11 | Reject zero-day duration | Minimum-one constraint returned | 422 | PASS | |
| T01-12 | Reject zero step target | Positive-target constraint returned | 422 | PASS | |
| T01-13 | Seven days at exactly 10,000 complete the challenge | Complete, seven qualifying days, longest streak seven | 200 | PASS | |
| T01-14 | Day 4 at 9,999 breaks the streak | Incomplete, six qualifying days, longest streak three | 200 | PASS | |
| T01-15 | Six qualifying days are insufficient | Incomplete, longest streak six | 200 | PASS | |
| T01-16 | Day 8 rejected in a 7-day preview | Allowed range reported as 1–7 | 422 | PASS | |
| T01-17 | Duplicate simulation day rejected | Duplicate day 1 identified | 422 | PASS | |
| T01-18 | Running rewards remain blocked | Schema flag false and reward-bearing Running config failed validation with the publication gate error | 200 / 200 | PASS | |
| T01-19 | Draft probes and preview write no participation data | Zero participant, activity, progress and reward-claim rows | SQL | PASS | |
| T01-20 | Published Steps challenge appears in discovery and overview | v1 appeared in discovery at 10,000. After v2, discovery showed 11,000 and the v1 member's seven-day overview still showed 10,000 steps with rewards disabled | 200 / 200 | PASS | |
| T01-21 | Unenrolled user cannot read progress | Progress rejected | 403 | PASS | |
| T01-22 | Concurrent joins and retry produce one active enrollment | One first join and two already-joined responses, all with the same enrollment ID | 200 / 200 / 200 | PASS | |
| T01-23 | Active listing and progress use pinned v1 | Returned by ACTIVE filter, progress enrollment ACTIVE with seven days, list status ONGOING | 200 / 200 | PASS | |
| T01-24 | Reject republishing the same version | Published-version conflict | 409 | PASS | |
| T01-25 | Create distinct v2 draft after v1 enrollment | New draft ID, version number 2 | 201 | PASS | |
| T01-26 | Unpublished 11,000-step v2 stays out of discovery | v2 update succeeded and discovery still served v1 at 10,000 | 200 / 200 | PASS | |
| T01-27 | Published v2 serves 11,000, v1 member still uses 10,000 | Discovery switched to v2 and the existing member's progress target stayed at 10,000 | 200 / 200 / 200 | PASS | |
| T01-28 | New member pins v2 and existing member stays on v1 | Two unique active participant rows joined to the expected version, target, timezone and STREAK rule | 200 / SQL | PASS | |
| T01-29 | Counters match unique joins and no reward state is written | Current and total = 2. Reward flag false. Zero definitions, claims, coin and XP transactions | SQL | PASS | |
| T01-30 | Remove only the T01 fixtures | Removed one challenge, two config versions, two activities, two enrollments, one counter and one audit row, plus three identities, profiles and auth users and one admin role. Verified zero leftovers after commit | SQL | PASS | |

### Defect backlog

| ID | Area | Reproduction and impact |
|---|---|---|
| T01-D01 | Admin draft list | Edit a draft title and save. PUT and detail GET return 200 and reopening the form shows the saved title. The `summary_only=true` list still renders the original title after reload. Use current draft presentation in the admin summary for draft records. |
| T01-D02 | Admin validation | Send the same otherwise-valid config with timezone `Asia/Unavailable` to `POST /admin/instances/validate` and `POST /admin/instances` under `/api/challenges-v2`. Validate reports `valid: true` with HTTP 200, then create rejects with HTTP 422 `Unknown IANA timezone`. Share timezone validation between the preflight and write routes. |

The 9,999/10,000 and seven-day completion boundaries used backend simulation. Physical step ingestion and elapsed-day progression were outside this run.

## 24. T02 Advanced challenge editing and versioning E2E (2026-12-15)

**Result** — 25 PASS, 4 FAIL. Reused Section 23 for baseline behavior. Used the existing UCGE Admin UI in Chrome, live loopback FastAPI and read-only PostgreSQL assertions. Backend `4a9d98b`, frontend `e89c5b3`. Six synthetic users with signed local sessions, two of them admins. The main Steps fixture used five days at 3,000 steps with STREAK in v1, then nine days at 8,000 steps with TOTAL_DAYS/PERIOD_COUNT and a new allowlist in v2. Real local step sync exercised pinned progress and reward issuance. Running rewards stayed blocked.

**Backup before writes** — Confirmed the server at `127.0.0.1:5432`, database `healthtribe` and the version schema. Backup `work/t02/healthtribe-pre-T02.dump` in the Codex workspace. Archive size 1,385,850 bytes, 2,282 TOC lines, full archive read succeeded. SHA-256 `2729779040220b07e3669931e6545b885ade5a4217e415fe640e7b43ddbdcdac`.

| Test ID | Expected | Actual | HTTP | Result | Defect |
|---|---|---|---|---|---|
| T02-01 | A fresh lock cannot edit published v1 | API rejected the write. Lock, published rules, activity and rewards stayed fixed | 409 | PASS | |
| T02-02 | v1 initial join and live step sync establish progress and rewards | 3,000 steps completed one of five days. Issued 10 silver and 3 XP across join and daily rewards | 200 / 200 / 200 / 200 | PASS | |
| T02-03 | Both Admin entry points prevent published edit attempts | Manage disabled Edit Config. The list pencil opened a form with Update Draft enabled | 200 | FAIL | T02-D01 |
| T02-03b | Browser creates v2 with its current lock | Submitted lock 2 and created distinct v2 DRAFT | 201 | PASS | |
| T02-04 | Concurrent edits from two admins get one commit and one visible conflict | Both sent lock 3. Winner persisted, lock advanced to 4 and loser saw Save failed | 200 / 409 / 200 | PASS | |
| T02-05 | Stale lock rejects version creation | Version lock mismatch | 409 | PASS | |
| T02-06 | Reject a second editable draft | Existing DRAFT conflict | 409 | PASS | |
| T02-07 | Reject incomplete update with zero activities and preserve lock | Request schema rejected empty activities. Lock stayed fixed | 422 | PASS | |
| T02-08 | Saved draft with contract-only source cannot publish | EXTERNAL draft saved, validation reported unintegrated source, publish rejected. v1 stayed published | 200 / 200 / 422 | PASS | |
| T02-08b | A stored draft with no activities cannot publish | Publish rejected a deliberately incomplete disposable v2 snapshot. Both version states stayed fixed | 422 / SQL | PASS | |
| T02-09 | Replace activities and linked rewards atomically | Valid edit returned HTTP 500. PostgreSQL raised `fk_reward_activity`; the original draft transaction rolled back | 500 / SQL | FAIL | T02-D02 |
| T02-09b | Save new duration, activity, rule and reward definitions to v2 | After resetting only the disposable v2 activity and reward rows for T02-08b, PUT saved nine days, 8,000 steps, PERIOD_COUNT and all three reward definitions. v1 stayed fixed | 200 / SQL | PASS | |
| T02-10 | Unpublished allowlist and rewards cannot affect new v1 enrollment | A user excluded by the draft enrolled on v1 and earned 7 silver and 2 XP. Admin reward read pointed to draft v2 | 200 / 200 / 200 / SQL | PASS | |
| T02-11 | Existing member's progress, rewards and claim IDs survive draft changes | One of five qualifying days, 10 silver and 3 XP, same claim IDs | 200 / 200 | PASS | |
| T02-11b | Ad hoc and saved validation both accept a valid activity-linked reward | Ad hoc valid. Saved validation reported missing `activity_code` even though DB linked `V2_ACTIVITY` to `STEPS_V2` | 200 / 200 / SQL | FAIL | T02-D03 |
| T02-12 | Admin displays v2 reward definitions and publishes v2 | Displayed three definitions and published v2 | 200 | PASS | |
| T02-13 | Published allowlist applies to new enrollments | Excluded fresh user denied. Eligible user admitted and pinned to v2 | 403 / 200 / SQL | PASS | |
| T02-14 | A v1 member's retry returns the existing active enrollment after v2 eligibility changes | Retry denied by v2 allowlist. v1 enrollment, progress and rewards remained accessible | 403 | FAIL | T02-D04 |
| T02-15 | Same live step count applies each member's pinned target and duration | 3,000 steps completed one of five days on v1 and zero of nine on v2 | 200 / 200 / 200 | PASS | |
| T02-16 | Reward reads honor version and omit inactive rewards for participants | Admin saw all three v2 definitions. Eligible member saw only active upcoming reward and earned 17 silver and 5 XP. v1 remained at 10 silver and 3 XP | 200 / 200 / 200 | PASS | |
| T02-17 | Meeting v2 activity target issues the v2 reward alone | 8,000 steps completed one v2 day. v2 totals reached 28 silver and 7 XP. v1 totals stayed fixed | 200 / 200 / 200 | PASS | |
| T02-18 | Definitions, claims and ledgers match versions and owners | Five claims matched their enrolled versions and reward rows. All five coin and five XP transactions matched the claim owners | SQL | PASS | |
| T02-19 | Admin can withdraw the live challenge | Withdrawal persisted with timestamp and actor | 200 | PASS | |
| T02-20 | Withdrawal hides challenge and bars enrollment while preserving history | Discovery omitted it, join and public overview returned 404, all three users retained progress and rewards | 200 / 404 / 404 / 6 × 200 | PASS | |
| T02-21 | Admin can archive with reason and lock | Reason sent and version lock advanced from 7 to 8 | 200 | PASS | |
| T02-22 | Archived challenge remains closed and historical reads succeed | Hidden with join and public overview returning 404. All three users retained their progress and rewards | 200 / 404 / 404 / 6 × 200 | PASS | |
| T02-23 | Archive blocks lifecycle mutations and retains history and audit | New version, edit, publish and re-archive all rejected. Two published configs, three participants, five claims and one archive audit row retained | 4 × 409 / SQL | PASS | |
| T02-24 | Archiving a live challenge directly closes discovery and enrollment | Second fixture disappeared from discovery. Join returned 404. DB recorded archive without withdrawal | 200 / 200 / 200 / 404 / SQL | PASS | |
| T02-25 | Remove only T02 fixtures and verify post-commit | Removed two challenges, three configs and three participations, five claims and both sets of five ledger transactions, progress, steps, six accounts and their dependent rows. Zero scoped rows remained | SQL | PASS | |

### Defect backlog

| ID | Area | Reproduction and impact |
|---|---|---|
| T02-D01 | Published edit UI | Open an active published challenge from the UCGE list using the pencil. It opens Edit Challenge and allows clicking Update Draft, while the Manage dialog disables Edit Config and the API correctly refuses the write. Align the list action with draft editability. |
| T02-D02 | Activity-linked reward draft edit | Save a draft with an `ACTIVITY_COMPLETION` reward linked to a draft activity. Submit a valid draft update with the current lock. PUT returns 500 because activity rows are deleted while `fk_reward_activity` still references them. Replace child reward rows before replacing the activity rows in the same transaction. |
| T02-D03 | Saved reward validation | Compare ad hoc and saved validation for an `ACTIVITY_COMPLETION` reward on an existing valid activity. Ad hoc reports valid and saved reports missing `activity_code`, despite the correct stored activity FK. Resolve `activity_id` to `activity_code` in the reward rows used by saved validation. |
| T02-D04 | Retry after eligibility change | Join open v1, publish v2 with an allowlist excluding the enrolled user, and retry join. HTTP 403 replaces the existing-enrollment response. Return the existing active enrollment before applying the latest version's eligibility rules for new enrollments. |

Fixture setup used local SQL for synthetic identities and for the deliberately incomplete v2 snapshot. Challenge operations and reward issuance used live endpoints. Application code and cloud configuration were untouched.

## 9. Cognito-Native Public Signup Migration
- **Root Cause**: `POST /api/auth/signup` in `routers/auth.py` invoked `create_transient_client().auth.sign_up(...)`, which raised an exception in `core/database.py` after Supabase removal, causing HTTP 500.
- **Changes**:
  - `services/parallel_auth_service.py`: Added `signup_with_cognito`, `confirm_cognito_signup`, `resend_cognito_confirmation`, and domain exceptions (`DuplicateSignupError`, `InvalidPasswordError`, `SignupRateLimitError`, `SignupConfirmationError`, `UserNotConfirmedError`). Removed legacy Supabase fallbacks from `login_with_parallel_auth`, `refresh_with_parallel_auth`, `validate_parallel_access_token`, and `request_password_reset_parallel`.
  - `routers/auth.py`: Replaced `auth_client.auth.sign_up` with `signup_with_cognito` (never auto-verifies email; returns `session: None` and `"Confirmation email sent"`), added `POST /api/auth/confirm-signup` and `POST /api/auth/resend-confirmation`, and mapped `UserNotConfirmedError` on `POST /api/auth/login` to HTTP 403.
- **Verification**: `tests/test_cognito_signup_regression.py` (10/10 tests passing) and `tests/test_auth_canonical_response_contract.py` (3/3 tests passing).

## 10. Phase 2 Authentication Verification
- **Security Fix Applied**:
  - `services/parallel_auth_service.py`: Fixed `signup_with_cognito` to pass `provider_user_id` directly to `_save_mapping` (avoiding `ensure_canonical_login_identity` failing with `"Application profile missing"` before profile upsert) and fixed `rollback_provisioned_cognito_user(email=email, user_id=provider_user_id)` keyword arguments.
- **Test Results**:
  - `tests/test_cognito_signup_regression.py` + `tests/test_auth_canonical_response_contract.py`: **13/13 passed**.
  - `tests/test_auth_dependency_security_behavior.py`: **4 errors** (pre-existing PyO3 `cryptography` re-import error when reloading `auth_deps` in `unittest`).
  - `tests/test_cognito_*.py` / `tests/test_p0_cognito_*.py`: pytest-based suites (0 tests discovered by `unittest`; `pytest` not installed in `.venv`).
- **Staging Readiness**: **GO** (with `COGNITO_USER_POOL_ID`, `COGNITO_CLIENT_ID`, `AWS_REGION` configured and public app client without client secret).

## 11. Final Release-Readiness Verification
- **Test Environment Fix**:
  - `pytest 9.2.0` was already installed in `.venv` (requires `DATABASE_URL` and `DIRECT_URL` targeting `healthtribe_test` per `tests/conftest.py`).
  - `tests/test_auth_dependency_security_behavior.py`: Fixed pre-existing `ImportError` / PyO3 `cryptography` re-initialization errors by preloading `import jwt` once at module level and adding `cognito_configured` / `_get_connection` attributes to the test's module stubs (all 4 security tests passing without weakening assertions).
- **Regression Fixes**:
  - `services/parallel_auth_service.py`: Added `expected_sub` verification to `rollback_provisioned_cognito_user` so rollback verifies `admin_get_user` `sub == expected_sub` before `admin_delete_user`. Removed remaining dead `service_client.auth.admin.*` calls in `resolve_email_login_account` and `update_password_parallel`.
  - `tests/test_cognito_signup_regression.py`: Expanded to 15 tests covering signup, confirmation, expired/invalid code, unconfirmed login rejection, duplicate/concurrent signup, rollback ownership safety, password reset, token validation, refresh, logout, and local auth.
- **Test Suite Summary** (`LOCAL_AUTH_ENABLED=false`, 25 auth/cognito/otp/apple/deletion/admin-discovery files):
  - **135 tests executed**: **131 passed** (+9 subtests), **4 failed** (pre-existing shim-refactor mock mismatches in `test_cognito_mobile_first_resolution.py` and `test_p0_otp_credentials_safety.py`), **0 errors**, **0 skipped**.
- **AWS Staging Read-Only Audit (`ap-south-1`, `healthtribe-staging` / `healthtribe-api-staging`, task def `:126`)**:
  - `APP_ENV=staging`, `LOCAL_AUTH_ENABLED` unset, `COGNITO_USER_POOL_ID` / `COGNITO_CLIENT_ID` set via Secrets Manager (pool `ap-south-1_2VgUbt450`).
  - App Client has `ALLOW_CUSTOM_AUTH`, `ALLOW_REFRESH_TOKEN_AUTH`, `ALLOW_USER_PASSWORD_AUTH`, `HasClientSecret=False`, `PreventUserExistenceErrors=ENABLED`.
  - ECS Task Role `healthtribe-api-staging-task-role` has `AdminCreateUser`, `AdminGetUser`, `AdminDeleteUser`, `AdminUpdateUserAttributes`, `AdminInitiateAuth`, `AdminRespondToAuthChallenge`, `AdminSetUserPassword` on `ap-south-1_2VgUbt450`.
  - **Staging AWS Config Blockers (NO-GO until updated)**: On user pool `ap-south-1_2VgUbt450`, `AdminCreateUserConfig.AllowAdminCreateUserOnly` is `True` (self-registration disabled) and `AutoVerifiedAttributes` is `None` (email auto-verification disabled).

## 12. Remaining Blockers Resolved & Staging Pool Audit (`ap-south-1_2VgUbt450`)
- **Fixes Applied**:
  - `tests/test_cognito_mobile_first_resolution.py` & `tests/test_p0_otp_credentials_safety.py`: Updated mock targets from compatibility shims (`cognito_auth`, `parallel_auth_service`) to actual implementation modules (`services.cognito_auth`, `services.parallel_auth_service`).
  - `services/parallel_auth_service.py`: Removed obsolete Supabase HTTP logout fallback and unused `httpx` import from `logout_parallel`.
- **Complete 135-Test Suite (`LOCAL_AUTH_ENABLED=false`, `healthtribe_test`)**: **135/135 passed** (+9 subtests), **0 failed**, **0 errors**, **0 skipped**.
- **Cognito Pool `ap-south-1_2VgUbt450` Audit**:
  - `LambdaConfig`: `DefineAuthChallenge`, `CreateAuthChallenge`, `VerifyAuthChallengeResponse` (UAT OTP Lambdas); `PreSignUp` = None, `PostConfirmation` = None.
  - `EmailConfiguration`: `COGNITO_DEFAULT` (50 emails/day limit); `VerificationMessageTemplate.DefaultEmailOption`: `CONFIRM_WITH_CODE`.
  - `SchemaAttributes`: `email`, `phone_number`, `name` all `Required: false, Mutable: true` (compatible with mobile OTP, Apple review, and admin provisioning).
  - Direct Cognito bypass audit: Because `healthtribe-uat-api` is a public client (`HasSecret: False`), direct Cognito `SignUp` would succeed once self-registration is enabled, **but** `validate_cognito_access_token` requires a row in `public.auth_identities` (`_mapped_user_id`), so unmapped Cognito principals are strictly rejected with HTTP `401` and cannot access APIs, obtain roles, or claim existing identities.
- **Required Staging AWS Change (Not Applied)**: Enable `AdminCreateUserConfig.AllowAdminCreateUserOnly=false` and `AutoVerifiedAttributes=["email"]` on `ap-south-1_2VgUbt450` while preserving all existing Lambda triggers, password policies, and recovery settings.

## 13. Approved Strategy: Backend-Controlled Cognito Signup (Immediate Login, Unverified Email)
- **Architectural Decision**: Keep Cognito self-registration disabled (`AllowAdminCreateUserOnly=true`) and `AutoVerifiedAttributes=None` on `ap-south-1_2VgUbt450` (no AWS config changes). Public website registration runs exclusively through FastAPI (`POST /api/auth/signup`) using Cognito administrative provisioning.
- **Implementation**:
  - `services/parallel_auth_service.py`:
    - `signup_with_cognito` checks `_identity_for_email`, `_mobile_in_use`, and `admin_get_user` before creating the user via `admin_create_user(MessageAction="SUPPRESS", email_verified="false")` and `admin_set_user_password(Permanent=True)`.
    - Atomically creates `public.profiles` (`profile_table().upsert`), `public.auth_identities` (`_save_mapping`), `public.user_identity_links` (`ensure_canonical_login_identity`), and issues an immediate session via `_cognito_login` (`USER_PASSWORD_AUTH`).
    - On any partial failure, `rollback_provisioned_cognito_user(..., expected_sub=provider_user_id)` and `_cleanup_failed_signup_records` clean up only the Cognito principal and DB rows created in that attempt.
    - `resolve_email_login_account` and `request_password_reset_parallel` reject unverified-email accounts that lack a verified mobile identity link (`user_identity_links.identity_type='mobile' AND is_verified=true`) or verified Cognito email (`email_verified='true'`).
  - `routers/auth.py`:
    - `POST /api/auth/signup` enforces sliding-window IP/email rate limiting (`_enforce_signup_rate_limit`, HTTP 429) and returns HTTP `201` with `user`, `"Signed up successfully"`, and `session: {access_token, refresh_token}`.
    - Optional `POST /api/auth/confirm-signup` and `POST /api/auth/resend-confirmation` endpoints remain preserved for future email verification rollout.
- **Account Recovery Mechanism**: Users with unverified emails cannot initiate email or SMS password recovery until they verify a mobile number via `POST /api/auth/link-mobile/send-otp` + `POST /api/auth/link-mobile/verify` (or verify email once email verification is enabled). Once a verified mobile identity is linked, recovery proceeds via `POST /api/auth/forgot-password` (SMS OTP) -> `POST /api/auth/reset-password`.
- **Verification**: `136 passed, 0 failed, 0 errors, 0 skipped (+ 9 subtests)` across all 25 auth/Cognito/OTP/Apple/deletion/admin-discovery test files (`LOCAL_AUTH_ENABLED=false`, `healthtribe_test`, Cognito mocked).
- **Staging Readiness**: **GO** (no AWS Cognito pool changes or frontend confirmation screen required).

---

## 25. T02–T16 Critical Path Verification on Local `healthtribe` (2026-12-16)

- **Backup Before Writes:** Verified `backend/backups/healthtribe_pre_t02_t16_20261216.dump` (`1,392,372` bytes, `pg_restore --list` `2,282` lines). Zero application/AWS changes; Running rewards kept blocked.
- **Module-Wise Results:**
  - **Combined Rules, Lifecycle & Adapters (`test_ucge_phase1`, `test_ucge_phase2`):** `test_ucge_phase1` **PASS (12/12)** (`ALL`/`ANY`/`AT_LEAST`/nested, weekly/cumulative, IST midnight, worker expiry + concurrency + cursor pagination). `test_ucge_phase2` **PARTIAL (1 PASS / 1 FAIL / 1 ERROR)**: `test_03` manual check-in PASS; `test_01` FAIL (stale registry set missing `RUNNING_DISTANCE`); `test_02` ERROR (**Defect `T03-D01`**). Steps (`test_step_challenges`) & KliK (`test_klik_your_meal_challenge`) previously verified in Sec 6/10/18.
  - **XP & Ranks (`test_ucge_phase4_xp_ranks`):** **PASS (3/3)** — accumulation, idempotency, multi-promotion, max rank, concurrent XP credits, audited reversal downgrade, rank admin CRUD/auth.
  - **Coins, Wallet, Conversion & Reversal (`_tmp_t02_t16_gaps.test_01`):** **PASS** against live `silver_per_gold=500` — denomination conversion/validation, credit idempotency, insufficient balance guard, 4-thread concurrent debit (1 OK, 3 `InsufficientWalletBalanceError`, 0 negative), reversal `outstanding_recovery_silver` + auto-offset, `/api/wallet/balance`, `/transactions`, `/conversion/options`, `401` unauth, `403` non-admin. *(Existing `test_ucge_phase3_wallet`, `phase5`, `phase7`, `phase10`, `currency_config`, `final_closure` **FAIL/ERROR** on `healthtribe` due to hardcoded `silver_per_gold=100` & `DELETE currency_configurations WHERE version_number > 1` FK conflict with v7 `coin_transactions`; `test_w1_currency_valuation` **UNTESTED/BLOCKED** by `healthtribe_test` guard.)*
  - **Streaks, Leaderboards & Achievements (`test_ucge_phase6_streak_freeze`, `test_ucge_phase8_leaderboards_achievements`, `_tmp_t02_t16_gaps.test_02`):** Auto-freeze milestone (`phase6.test_01`) **PASS**; leaderboards (`phase8.test_01`) **PASS**; custom rule achievement create & dynamic `silver_per_gold=500` preview **PASS**. Paid streak repair (`phase6.test_02`) and full achievement unlock/reversal (`phase8.test_02`) **UNTESTED end-to-end** due to hardcoded `silver_per_gold=100` in existing suites; `ConversionExecute` live rate swap **UNTESTED**.
  - **Eligibility, Lifecycle & Challenge Rewards (`_tmp_t02_t16_gaps.test_02`):** **PASS** — `min_xp` eligibility (`403` -> XP credit -> `200` + `JOIN` reward), `max_participants=1` capacity (`409` -> `quit` -> `200`).
  - **Tribes (`_tmp_t02_t16_gaps.test_03`):** **PASS** (with `T03-D03` note) — create `PUBLIC`/`PRIVATE` (`201`), unauth (`401`), join `PUBLIC` (`200`), join `PRIVATE` (`200` non-`ACTIVE`), members (`200`), non-owner delete/role rejected (`400`/`403`), owner role promote (`200`), leave (`200`), delete (`200`), deleted get (`404`).
- **Critical Defects:**
  - **`T03-D01` (Code Bug — `services/activity_adapters.py:438`):** `reconcile_story_challenges` selects `challenge_id::text` from `public.stories`, raising `psycopg2.errors.UndefinedColumn: column "challenge_id" does not exist`.
  - **`T03-D02` (Test/Env Mismatch — `test_ucge_phase3/5/6/7/8/10/currency_config`):** Suites hardcode `silver_per_gold=100` and attempt `DELETE FROM currency_configurations WHERE version_number > 1`, failing against `healthtribe`'s active v9 (`500`) and v7 FK-referenced `coin_transactions`.
  - **`T03-D03` (Minor Auth Status — `routers/tribes.py` `delete_tribe` / `verify_tribe_access`):** Non-member/non-owner `DELETE /api/tribes/{id}` returns HTTP `400` instead of `403`.
  - **`T03-D04` (Stale Test — `tests/test_ucge_phase2.py:109`):** `test_01` capability set omits `'RUNNING_DISTANCE'`.
- **Cleanup Verified:** Deleted temporary test file `tests/_tmp_t02_t16_gaps.py` and verified all 12 baseline `healthtribe` table counts match pre-run counts (`profiles=47`, `challenges=17`, `challenge_participants=18`, `challenge_reward_claims=2`, `coin_transactions=6`, `xp_transactions=0`, `tribes=5`, `tribe_members=14`).

---

## 26. T01/T02/T03 Defect Resolution & Regression Closure (2026-12-16)

- **Backup Before Writes:** Verified `backend/backups/healthtribe_pre_defect_fixes_20261216.dump` (`1,396,443` bytes, `2,282` `pg_restore --list` lines). Zero Flutter/AWS/production changes; Running rewards kept blocked.
- **Defects Resolved (P1 first, then P2):**
  - **`T03-D01` (P1 — `services/activity_adapters.py`):** Removed non-existent `stories.challenge_id` column from `reconcile_story_challenges._load` `SELECT`; uses caller-supplied `challenge_id`.
  - **`T02-D02` (P1 — `repositories/challenges.py`):** Deleted child `challenge_rewards` for `config_version_id` before deleting `challenge_activities` in `update_official_challenge`, resolving `fk_reward_activity` `500`.
  - **`T02-D04` (P1 — `repositories/challenges.py`):** `join_official_challenge` now returns existing active (`status != 'ABORTED'`) enrollment (`already_joined=True`) before applying latest version's capacity/eligibility checks.
  - **`T01-D02` (P1 — `services/admin_challenge_service.py`):** `validate_admin_challenge_config` now invokes `_validate_admin_challenge_timezone` so `/admin/instances/validate` and `/admin/instances` reject unknown IANA timezones consistently.
  - **`T02-D03` (P1 — `services/admin_challenge_service.py`):** `validate_admin_challenge_config` now validates `definition["rewards"]` (which resolves `activity_id` -> `activity_code` via `activity_id_to_code`).
  - **`T01-D01` (P2 — `routers/challenges.py`):** `admin_list_challenges(summary_only=True)` batch-overlays `challenge_config_versions.presentation['title']` onto draft rows (`published_at IS NULL`). *(Note: `q=` search still filters `challenges.title` in SQL prior to overlay.)*
  - **`T02-D01` (P2 — `aws_frontend/learn-hub/src/components/admin/ucge/OfficialChallengesTab.tsx`):** Disabled list Edit pencil on non-`DRAFT` or archived challenges (matching `ChallengeDetailDialog` `Edit Config` guard); updated `src/test/ucge-admin.test.tsx`.
  - **`T03-D03` (P2 — Verified Non-Bug in `routers/tribes.py` / `core/auth_utils.py`):** Non-owner `DELETE /api/tribes/{id}` and `PATCH .../role` (`role="ADMIN"`) both return `403`; prior `400` came from lowercase `"admin"` schema validation.
  - **`T03-D04` (P2 — `tests/test_ucge_phase2.py`):** Added `'RUNNING_DISTANCE'` to expected `by_type` registry set.
  - **`T03-D02` (P2 — Legacy UCGE Tests):** Removed unsafe `DELETE FROM public.currency_configurations WHERE version_number > 1` and updated `test_ucge_phase3_wallet`, `phase5`, `phase6`, `phase7`, `phase8`, `currency_config`, `phase10_complete`, `phase10_regression`, and `final_closure` to use dynamic `get_active_currency_config()` and restore prior active version without mutating historical rates.
- **Reusable Regression & Missing Critical Tests Added:**
  - Created `backend/tests/test_t01_t03_defect_regressions.py` covering `T01-D01`, `T01-D02`, `T02-D02`, `T02-D03`, `T02-D04`, `T03-D03`, and **Currency Conversion Execute API** (`/api/wallet/conversion/preview` + `/execute` + idempotency + stale-version rejection + wallet/ledger balance).
  - Paid streak repair (`test_ucge_phase6_streak_freeze`), achievement unlock & reversal (`test_ucge_phase8_leaderboards_achievements`), and story reconciliation (`test_ucge_phase2`) verified via updated suites.
- **Verification Results (Local `healthtribe`):**
  - `aws_frontend/learn-hub` (`npx tsc --noEmit` + `vitest run src/test/ucge-admin.test.tsx`): **30/30 PASS**.
  - `test_t01_t03_defect_regressions` (`3/3`) + `test_ucge_phase2` (`3/3`) + `test_ucge_phase3_wallet` (`6/6`) + `test_ucge_phase4_xp_ranks` (`3/3`) + `test_ucge_phase5_rewards` (`2/2`) + `test_ucge_phase6_streak_freeze` (`2/2`) + `test_ucge_phase7_admin` (`4/4`) + `test_ucge_phase8_leaderboards_achievements` (`2/2`) + `test_ucge_currency_config` (`1/1`) + `test_ucge_phase10_complete` (`4/4`) + `test_ucge_phase10_regression` (`3/3`) + `test_ucge_final_closure` (`2/2`): **35/35 PASS** across all 12 suites.
  - Clean-DB regression after restoring `healthtribe_pre_defect_fixes_20261216.dump`: `test_step_challenges` (`8/8`) + `test_klik_your_meal_challenge` (`8/8`) + `test_ucge_phase1` (`12/12`) = **28/28 PASS** (`0` leftover rows; all 13 baseline counts verified exact).
  - **BLOCKED / Remaining Risks:** `test_w1_currency_valuation.py` remains **BLOCKED** on `healthtribe` by its `healthtribe_test` migration guard; `POST /api/wallet/silver-club/sync` returns `503` on local `healthtribe` because `public.silver_club_memberships` table is not migrated there; pre-existing `healthtribe` user `79c73dcf-4463-43fe-9d68-da185750a9e9` has a historical wallet/ledger drift (`21000` vs `22000`) left untouched.

## 27. Fixed currency policy and T01/T02 follow-up (2026-12-16)

- **Change summary / scope:** Backend wallet, Admin Wallet, and Official Challenge bug fixes. Central policy is `SILVER_PER_GOLD = 1000` in `services/wallet_service.py`, shared with commerce and exposed as `policy_silver_per_gold` in the Admin currency overview. Admin displays the fixed policy and the effective version. Admin PUT accepts paise valuation updates and rejects ratio fields. Validate/preview can still model a proposed ratio for planning. Live wallet conversions continue to use the effective version. Reward amounts remain configurable, XP remains independent, and the Running reward gate remains closed.
- **Join and draft search:** Existing official enrollments resolve before window, capacity, and eligibility checks. Active retries return the original enrollment, terminal statuses yield 409 with the stored status, and closed enrollment yields 404 for a newcomer. The Admin list uses the latest unpublished presentation title for matching and sorting before pagination, with the stored title as fallback.
- **Wallet drift / risk:** Local user `79c73dcf-4463-43fe-9d68-da185750a9e9` stored 21,000 legacy Silver-equivalent against 22,000 across six ledger entries. The 10 Dec 19:03:37 IST split-wallet challenge reward added 1,000 Silver with a null legacy `balance_after`; the 19:05 conversion pair nets to zero in the combined ledger. Split Gold reconciles at 22. Split Silver is stored at 0 against a ledger sum of -1,000 because the 15:35:43 legacy reward supplied the 1,000 opening Silver without a denomination entry. Historical rows and balances were preserved.
- **Silver Club blocker:** `public.silver_club_memberships` is absent in local `healthtribe`. The existing additive migration is `migrations/sql/20261210_silver_club_membership.sql`, with runner `migrations/runners/apply_silver_club_membership_migration.py`. Silver Club sync remains blocked until that schema change is applied.
- **500:1 → 1000:1 plan, pending activation:**
  1. Confirm the 500:1 effective row, current paise valuation, and no scheduled version that would supersede the new ratio. Record current raw wallet balances, ledger totals, historical config and challenge snapshots, known drift, and the conversion policy. Preview the 1000:1 impact. Legacy display changes (e.g. 5,000 Silver displays as 5 Gold instead of 10) and implied Silver value changes. Raw Silver units, split balances, and XP stay the same.
  2. At the approved UTC cutover, pause or drain currency conversions and coordinate Admin monetary-valuation writes. Through the audited internal versioning path, append one new effective configuration using `SILVER_PER_GOLD` and carry forward the effective paise valuation. Use an explicit operator and reason. Verify 500:1 is still represented in history and the cutover was recorded once. Preserve all historical rates, wallet balances, ledger rows, and existing challenge version snapshots.
  3. Verify new conversion quotes and new challenge snapshots use 1000:1, old preview versions require refresh, and pre-cutover history still renders from its stored snapshots. Verify split and legacy balances against the baseline, configurable reward amounts, independent XP, and the Running reward gate before resuming conversions. If a cutover rollback is approved, pause conversion and append an audited compensating 500:1 version, retaining all intervening versions and transactions. Code-only rollback before activation is an ordinary revert of this change.
- **Targeted verification:** Admin TypeScript passed and Vitest **30/30** both before and after this change. The recorded **31st** case was the combined Running UI regression in Admin commit `e89c5b3` on `local_testing` and is absent on `uat/moderation-portal`. Backend **3/3** focused tests passed on `healthtribe_test` after adding its missing presentation and paise-valuation columns and normalizing the existing active test row's status. The existing conversion-execution scenario was deselected. Local `healthtribe` remains on v9 at 500:1.

## 28. Cutover and historical reconciliation preflight (2026-12-16)

- **Database scope:** Verified `current_database() = 'healthtribe'` before inspecting local PostgreSQL in read-only transactions. This preflight performed no database writes. Backend database tests are **BLOCKED** under the healthtribe-only rule because `tests/conftest.py` requires both URLs to target `healthtribe_test`.
- **Currency baseline:** v9 is effective at 500 Silver and 100 paise per Gold. Eight historical versions are present, with no scheduled rows. Conversion policy v3 is enabled with a 1,000-Silver minimum and no daily cap. Five legacy-combined wallets total zero Silver-equivalent. One split wallet holds 22 Gold and 0 Silver with a legacy balance of 21,000. Sixteen published challenge versions pin 1000:1. The other published version, `9676ec60-3acc-4931-9c03-7a150d9fff60`, has a null rate snapshot and zero active versioned reward rows. Preserve it as recorded and recheck before cutover.
- **Fixed 1000:1 cutover plan, pending approval:** Reconfirm the baseline and scheduled rows. Capture before-state for wallet balances, ledger and reward snapshots, and version metadata. Preview legacy display and Silver monetary value changes. At the approved UTC window, pause or drain conversion execution and coordinate valuation writes. Append one audited 1000:1 configuration from the central policy with 100 paise per Gold and close v9's effective interval. Maintain raw balances, existing transactions, historical rate values, reward snapshots, and XP. Verify stale v9 quotes require refresh, new conversion quotes use 1,000-Silver increments and still enforce policy v3, and historical reads retain earlier snapshots. Verify new challenge snapshots, independent XP, configurable reward amounts, and the closed Running rewards gate. Check the commerce Gold-redemption valuation gate, which accepts the 1000:1 / 100-paise combination. Resume conversion after the checks. If an approved rollback is needed, append an audited compensating 500:1 version and retain any transactions generated at 1000:1.
- **Historical wallet reconciliation plan:** For user `79c73dcf-4463-43fe-9d68-da185750a9e9`, cross-check the six retained rows against reward claims and conversion records and reconcile by storage era. Treat legacy reward `728a78f6-b33f-4ef0-a34e-306d2333c12c` (+1,000 Silver-equivalent, untagged) as opening Silver in the read-only split reconciliation. Tagged Silver activity is +10,000 +1,000 −12,000, so opening 1,000 plus tagged activity equals the stored 0 Silver. Gold is 10 +12 = 22, matching the stored Gold. Report the +1,000 split reward `4d2606fa-e002-4bba-a558-b14aab96ede0` as a post-split movement explaining the legacy 21,000 versus combined ledger 22,000. Keep this attribution traceable to the original rows and separate from spendable amounts. The two gaps describe accounting across the storage transition and earn no additional credit. Document any unresolved lineage before requesting approval for a future reconciliation display change or adjustment.
- **Silver Club:** `public.silver_club_memberships` is absent and `public.profiles` exists. `migrations/sql/20261210_silver_club_membership.sql` is already in the UAT manifest and has a dedicated runner. Sync maps the missing table to HTTP 503. After a separately approved application to local `healthtribe`, verify the table, `user_id` PK/FK, RLS, and revoked client-role grants. A write-path sync smoke test needs an authorized controlled account because sync can issue rewards.
- **Admin Running regression:** Vitest **30/30** on `uat/moderation-portal` (`a1f42e7` plus working changes). Git comparison found one additional combined case at `e89c5b3` on `local_testing`, covering metre/kilometre conversion, reward and achievement guards, leaderboard rendering, and session invalidation. The current branch lacks the case and differs in the related UI and API client. Port the regression with its matching UI/API support if approved as a separate change, using mocks and keeping the reward gates closed. Backend gate evaluated false in this preflight.

## 29. Approved local currency cutover and Silver Club (2026-12-16)

- **Target and verified backup:** Connected only to local PostgreSQL and verified `current_database() = 'healthtribe'` before inspection, cutover, and API probes. Acquired both currency advisory locks and table locks to pause conversion and protected writes. Created `backups/healthtribe_pre_fixed_currency_cutover_20261216T060511496645Z.dump` (1,402,583 bytes, SHA-256 `79b2229e062dd4c5a60d225d0ef5cd0dfd7936abe6f188067ae87a99fb3fad8a`). Verified the archive table of contents and read/decompressed the full archive to the null device.
- **Activation:** v10 became effective at `2026-12-16T06:05:12.039110Z` at **1,000 Silver and 100 paise per Gold**. Audit row `e32b7dec-c892-4053-ac7a-46e68ac749e6` records the approved operation under dedicated local maintenance actor `f94e9eb3-7ff4-574c-93bf-10ba31d8e0f4` and records `balances_revalued=false`. Closed only v9's validity and status. v1–v8 and v9's historical rate were verified intact. Conversion policy v3 was preserved, and the commerce valuation gate accepts the new combination.
- **Integrity:** Both historical 1,000-Silver reward entries were traced to claims. Verified the split wallet's opening Silver and the post-split reward explain the recorded discrepancies. Fingerprinted existing wallets, coin ledger and conversion rows, conversion policies, challenge versions and reward definitions/claims, achievements, and XP before and after the cutover within the transaction. All matched. The known 21,000 versus 22,000 combined drift was preserved.
- **Silver Club:** Verified the profiles primary key and migration privileges. Applied the body of `20261210_silver_club_membership.sql` in the guarded cutover transaction. Verified membership primary and foreign keys, RLS, and client-role grants. Committed the schema and currency version together and released the maintenance locks.
- **Local API verification:** Used an in-process FastAPI client with signed local authentication enabled only for the probe process and an isolated synthetic account in a rollback transaction. Verified v10 quote, 1,000-Silver increments, fractional and stale-v9 rejection, successful conversion, and idempotent retry. Verified Silver Club sync before claim, badge claim, a single 100-Silver profile reward, and repeated sync without another credit. The wallet and denomination ledger reconciled at 1 Gold and 1,100 Silver. Rolled back the fixture and verified no synthetic user, wallet, transaction, or membership remained.
- **Admin Running restoration:** Ported the combined regression and its matching Running-only UI/API support from `e89c5b3` into `uat/moderation-portal`. Deliverables cover metre/kilometre input, challenge and achievement reward gates, Running leaderboard rendering, and audited session invalidation. TypeScript passed and Admin Vitest passed **31/31**. Running rewards still evaluated disabled. Code rollback can revert the Running-only diff. A currency rollback would require a separately approved audited compensating version. The Silver Club table is additive and should be retained.
- **Test guard:** The standard backend database suite remains **BLOCKED** by its `healthtribe_test` requirement. The guard was left in place and no test database was used.

## 30. KliK Your Meal journey assessment (2026-12-16)

**Scope and evidence.** All three project directories exist. Backend `local-testing` and Flutter `aws-production-migration` started clean. Admin `uat/moderation-portal` had 10 existing modified files. Read relevant backend memory and Flutter `docs/app_upgrade/migration_memory.md` (the root copy is absent). Inspected source and PostgreSQL `127.0.0.1:5432/healthtribe` with transaction read-only verified. Static assessment only. No application run, API requests, camera smoke tests, AWS access, migrations, or changes outside this note.

### Screen and journey status

| # | Function | Status | Current path and required integration |
|---|---|---|---|
| 1 | Meal photo capture/upload | IMPLEMENTED | `FullCameraScreen` → `NutritionService.scanFood` compresses/uploads the actual file. Nutrition image reads use the authenticated owner route. Keep the returned media reference through save. |
| 2 | AI detection/estimation | IMPLEMENTED | Gemini returns detected items, serving descriptions, totals and inference identifiers. `NutritionScanResult` and the result screen consume the real response. Preserve inference lineage through reruns and handle no-food/error states. |
| 3 | Food/portion editing | PARTIAL | `NutritionCaptureResultScreen` supports add/edit/remove, serving adjustment, food search and AI correction. Diary persists adjusted macros and name per item, with no saved portion field. Persist serving data and rehydrate edit state. |
| 4 | Meal save/diary | PARTIAL | Standard KliK uses `saveMealBatch` (SQLite atomic save, queued individual server POSTs, bounded sync wait). The promotional challenge passes `saveChallengeMeal`; the result screen returns early and saves only a device-local photo and summaries. Both paths need one grouped, idempotent server save and a pending/confirmed receipt. |
| 5 | Challenge progress/meal rewards | PARTIAL | Official UCGE auto-reconciles qualifying diary records across enrollments with versioned duration, source/slot filters and capped rewards. `OfficialChallengesService` already binds reads/join. The promo uses local join, one meal per day, 30 days, 2 Gold and 50 TP. The standard capture also attempts a fixed 50-TP claim; the coordinator has an optional hardcoded breakfast/lunch/dinner triplet. Use UCGE claims and server progress, remove duplicate/client reward decisions for this journey. |
| 6 | Selfie capture/upload/retake/skip | PARTIAL | `_SelfiePage` uses front camera, retake, cancel/skip and local file save. Existing StoryService upload is for social posting. Add private meal-selfie upload/attach and keep skip independent of meal save. |
| 7 | Selfie association | MISSING | Device-local `LocalMealDay.selfiePhoto` is keyed by day index. The API/schema has no owner-scoped saved-meal ID and selfie link. Bind to the server meal ID, including when one photo contributes to multiple eligible enrollments. |
| 8 | Selfie post/bonus | PARTIAL | `_MealDayPage` opens `PostVideoPage` with a two-file carousel and a hashtag. StoryService has real upload/post bindings. UCGE STORY handles generic published stories by audience and story ID. Local demo gives 3 Gold plus cashback on selfie save. The standard share sheet also shows an unconfirmed fixed 5-coin celebration and a mock copy link. Add durable verified meal/selfie/story association, a configurable bonus and confirmed claim UI. Local story schema drift blocks the keyed composer path. |
| 9 | Day timeline/thumbnails | PARTIAL | Official progress returns dated days, states, counts and per-activity `action_parameters.meal_slot` when configured. The promo shows 30 numbered days and local file thumbnails. Project owner-visible saved meals per day/slot and render duration, dates and slots from server config. |
| 10 | Previous Meals collage | PARTIAL | `_MealDayPage` renders meal/selfie files and local macro totals. Date-scoped diary reads and protected meal images exist. Group photos by canonical meal, use protected URLs and handle absent selfie/media and pending sync. |
| 11 | Following / Your Activity | MISSING | No KliK feed binding found. The similarly labeled Running screen uses a hashtag-filtered friends feed and local runs. Generic StoryService / story provider and own profile reads exist. Friends is accepted buddies plus self, distinct from accepted follows. Bind typed KliK posts for Following and owner-scoped saved/posted activity for Your Activity. |

### Existing API and data inventory

- **Nutrition** (`routers/nutrition.py`, `repositories/nutrition.py`, `integrations/storage.py`). Under `/api/nutrition`, `POST /scan-food` takes multipart `image` with optional UUID `session_id`, returns `items` (name, macros, serving description), `total`, `image_url`, session/inference/event IDs and model metadata. `GET /images/file/{object_path}` returns owner-authorized media. `POST /inference/{id}/feedback` takes `correction_text` and optional `feedback_type=correction`, returns success/event/session/inference IDs. `POST /inference/{id}/rerun` uses stored feedback and returns corrected items/totals and new inference ID. `GET /food-search?q=` returns `results, source`. `POST /diary` takes `meal_type,date?,food_item,source?,image_url?,inference_id?`, returns one created entry (201). `GET /diary?date=` returns `{date,meals}` grouped by type. `PUT /diary/{id}` accepts date/type/name/macros/icon and returns the edited row; `DELETE /diary/{id}` deletes it; `GET /summary?date=` returns totals and goals. `nutrition_diary(id,user_id,date,meal_type,name,calories,protein,carbs,fat,fiber,icon,source,image_url)` stores one item per row. `ai_inferences(id,user_id,session_id,original_inference_id,inference_type,status,response_data,image_url)` and `user_events(inference_id,entity_id,event_type,event_data)` carry provenance. Search uses `food_items_cache(serving_description, macros)`. Flutter uses `lib/core/services/nutrition_service.dart` and `lib/core/models/nutrition_model.dart`.
- **UCGE/wallet/XP** (`routers/challenges.py`, `repositories/challenges.py`, `services/official_challenge_activity.py`, `services/reward_engine.py`, `services/wallet_service.py`, `services/xp_service.py`). Under `/api/challenges-v2`, `GET /official/available`, `GET /official/{id}/overview`, `POST /official/{id}/join` and `GET /official/enrollments` expose published config and user enrollment. `GET /official/{id}/progress` returns enrollment, date-based days/activities, duration, streak and status; `GET /official/{id}/rewards` returns earned claims, upcoming definitions, net Silver and XP. Admin instance create/update, versioning, validate/preview/publish, config-schema and activity-sources already support versioned rules, slots, Gold/Silver/XP amounts and caps. Wallet `GET /api/wallet/{balance,transactions}` returns balances/ledger; XP `GET /api/xp/{summary,transactions}` returns account/ledger. `challenge_config_versions(duration_days,rules,activity_reversal_policy,silver_per_gold_snapshot)`, `challenge_participants(config_version_id,cycle_started_at,cycle_ends_at,timezone)`, `challenge_activities(source_type,source_filter,target_value,is_required)`, `challenge_activity_logs(activity_date,source_reference_id,status,metadata)` and `challenge_daily_progress` support projections. `challenge_rewards(coins,xp_amount,frequency,reward_rule,max_claims_per_day,max_claims_per_cycle)` and `challenge_reward_claims(participant_id,reward_id,claim_key,coin_transaction_id,xp_transaction_id)` feed `user_coin_wallets`, `coin_transactions`, `user_xp_accounts` and `xp_transactions`. Claims and ledger idempotency are already enforced. Flutter uses `OfficialChallengesService`, official challenge provider/models and `WalletService`. Effective currency v10 is 1,000 Silver/Gold and 100 paise/Gold. Local meal configs found were four one-day versions; two carried a 1,000-Silver completion reward. No local per-meal or selfie definitions were found. Reward configuration and JOIN already exist, superseding the older KliK handover gaps.
- **Stories/feed** (`routers/stories.py`, `routers/users.py`, `services/activity_adapters.py`, `services/moderation_atomic_social_media.py`, `integrations/storage.py`). `POST /api/stories/upload` takes multipart `file` and returns `url,image_url,filename`. `DELETE /api/stories/upload` cleans unused uploads. `POST /api/stories/` takes `audience,image_urls,caption?,location?,challenge_id?,idempotency_key?` and returns a serialized Story. `GET /api/stories/{friends,challenges,discover}?page=&limit=` returns visible story lists; `GET /api/stories/user/{id}` returns visible profile stories; `GET /api/users/{id}/following` provides follow relationships. `stories(id,user_id,image_urls,audience,created_at,deleted_at,expires_at)`, `moderation_media_upload_intents(uploader_user_id,bucket_name,object_key,status,attached_target_id)`, `user_relationships(follower_id,following_id,status)`, `user_blocks` and `profiles.is_private` support moderation, visibility and media. Flutter uses `lib/core/services/story_service.dart`, `story_provider.dart`, `post_video_page.dart` and `story_posting_progress_screen.dart`. Local `stories.challenge_id`, `stories.idempotency_key` and their indexes are absent, even though the posting client supplies a key. Existing migration is `migrations/sql/20261211_01_stories_idempotency_and_challenge_id.sql`. This is a schema/code mismatch confirmed by inspection.

### Proposed backend work and exact touch points

1. **Canonical meal save.** Extend `routers/nutrition.py` and `repositories/nutrition.py` with owner-scoped transactional grouped create/edit/delete/read, keeping existing single-item contracts. Proposed `POST /api/nutrition/meals` accepts stable client key, date, slot, validated scan/media reference and edited items with serving data. Return meal ID, diary rows, media and confirmed/pending reward state. Add a future migration under `migrations/sql/` for a meal parent (owner, date, slot, original scan, private photo/selfie references, retry key), nullable diary meal FK and serving data. Use a unique owner/retry key and unique verified original-scan identity where applicable. Keep historical rows readable and use existing provenance for verified grouping. Reconcile changes and deletion after the committed meal; preserve account aliases, enforce evidence ownership and align media cleanup/erasure in `services/account_erasure_service.py`. Review same-slot date moves in `services/official_challenge_activity.py`: the existing conflict update keeps the original activity date for a reused scan key.
2. **Private selfie and verified post reward.** Add optional multipart attach/replace on the saved meal and allow skipping with no write. Extend `routers/nutrition.py`, `routers/stories.py`, `services/moderation_atomic_social_media.py` and `integrations/storage.py` to reuse protected assets and commit an explicit meal/story association. Use the existing story migration in a later approved implementation. Store story association with FK and uniqueness, and validate exact owned meal/selfie evidence, audience and eligibility server-side. Extend `services/activity_adapters.py` with typed KliK evidence and a meal-based key so deleting/reposting or concurrent retries cannot issue duplicate bonuses. Use the existing `STORY`/UCGE reward path, with a non-required activity and configurable amounts. Add durable reconciliation for committed posts whose reward sync fails. Handle edit/delete/revocation through the existing claim/ledger paths. Reserve wallet and XP services for issuing and reversing verified claims. Keep Running financial reward gates closed. Exclude cashback and partner offers.
3. **Rules and projections.** Extend `services/reward_engine.py` for per-event daily cap accounting if using `PER_ACTIVITY`: current event scope keys fall into the common `all` bucket. Use stable meal-level credit and existing participant/reward uniqueness. Preserve independent XP. Use activity/required slot config and published duration, with no UI defaults for qualification. Extend `routers/challenges.py` and `repositories/challenges.py` with owner-only per-slot meal IDs and protected thumbnails; add paginated grouped meal history to nutrition, and add typed following-story filtering in `routers/stories.py` using accepted follows, blocks and existing privacy/moderation. Compose Your Activity from owner meal history plus linked stories. Reuse request/response denomination fields and confirm claim projections after retries. Confirm policy for whether a private selfie alone earns a bonus, cap scope across challenges and selfie retention before implementing those options. Base scope is bonus on verified publication.

### Frontend integration touch points

- Flutter `lib/features/challenges/presentation/screens/{challenge_experience,local_meal_challenge_page}.dart` and `lib/features/challenges/services/{local_meal_challenge_store,klik_meal_widget,challenges_coordinator}.dart`: route promo into official enrollment, hydrate from server, retire local demo totals/cashback and fixed triplet for KliK, and update widget/timeline/collage from confirmed data. Extend `lib/features/challenges/domain/models/official_challenge_models.dart`, `services/official_challenges_service.dart` and `providers/official_challenges_provider.dart` within the challenges feature.
- Flutter `lib/features/nutrition/presentation/screens/{full_camera_screen,nutrition_capture_result_screen,nutritionpage}.dart`, `lib/core/services/nutrition_service.dart`, `lib/core/models/nutrition_model.dart`, `lib/core/database/nutrition_local_store.dart` and `lib/features/nutrition/presentation/widgets/{meal_logged_reward_sheet,meal_share_sheet}.dart`: use one retryable meal write with per-item serving data, propagate server meal ID, show pending sync and reconcile confirmed claims. Refresh diary, official progress, rewards and wallet on confirmation.
- Flutter `lib/core/services/story_service.dart`, `lib/features/stories/providers/story_provider.dart`, `lib/features/stories/domain/models/{story_draft_model,story_post}.dart` and `lib/features/stories/presentation/screens/{post_video_page,story_posting_progress_screen}.dart`: carry meal association through the composer and retries, show bonuses from claims and bind feed/detail to typed posts and protected media. Admin `src/components/admin/ucge/ChallengeFormDialog.tsx` and `src/services/challenges.ts` already cover duration and reward amounts. Extend them only if new typed eligibility must be surfaced in the editor or its schema types.

## 31. Consolidated KLiK Your Meal backend (2026-12-16)

- **Implementation.** Added owner-scoped grouped meal create/read/edit/delete, diary item portions and quantities, stable request/scan identity, private selfie upload/retake, explicit publication through atomic Stories media attachment, meal-specific UCGE claims and reversal, grouped timeline/history, and accepted-follow/owner activity feeds. A grouped mutation and its UCGE ledger changes commit together. Linked story deletion and bonus reconciliation also commit together. The published story stays independent of retaking or deleting the private meal media. Flutter and Admin wiring is pending. Historical individual diary rows remain available through legacy diary reads.
- **Business rules.** Admin uses pinned duration and nutrition slot filters, plus optional `STORY` activity filter `meal_selfie: true` and existing `CUSTOM_RULE/PER_ACTIVITY` definitions. Source keys use original scan identity for meal awards and stable meal identity for selfie awards. Day caps use the challenge-local activity date. A deleted/reposted story cannot issue the same claim again. Currency v10 remains 1,000 Silver and 100 paise per Gold. Running financial gates remain closed. XP uses the existing independent ledger. No reward definitions were seeded.
- **Local database.** Verified PostgreSQL `127.0.0.1:5432/healthtribe`. Before migrations, created and read through `backups/healthtribe_pre_klik_20261216T083141340932Z.dump` (1,420,604 bytes, SHA-256 `c38fd84070f1d0a41c8a8e30eecbe7254c4d92a763f0f052ddcf18d12757ebcf`). Applied the unchanged `migrations/sql/20261211_01_stories_idempotency_and_challenge_id.sql` and new additive `migrations/sql/20261216_01_nutrition_meals.sql` in a single local transaction. Verified the story columns and indexes, grouped diary columns and RLS. No historical row updates, AWS operations, or branch changes.
- **Targeted verification.** `python -m scripts.verify_klik_meals_local` passed against local PostgreSQL, with synthetic fixtures rolled back and absence of probe accounts verified. Covered retry and scan duplication, atomic failure rollback, edited portions/date, pinned day/slot projection, per-event daily caps, selfie ownership/signature checks, post rollback/retry/repost/reversal, grouped history, accepted follows and blocks, and legacy diary read/create/edit/delete. Used in-process API requests and stubbed storage I/O and authentication for probe fixtures. Device, real asset delivery, and separate-connection concurrent requests were not smoke-tested. Standard pytest database suites are **BLOCKED** by the existing `healthtribe_test` guard and were left unrun. Python compile and Git whitespace checks passed.
- **Handover.** See `docs/klik_meal_backend_handover.md` for all request/response contracts, Flutter retry and refresh behavior, and the Admin optional selfie/reward bindings. Preserve the existing Flutter and Admin worktrees.
- **Exact changed files.** `main.py`, `memory.md`, `docs/klik_meal_backend_handover.md`, `migrations/sql/20261216_01_nutrition_meals.sql`, `repositories/challenges.py`, `repositories/nutrition_meals.py`, `routers/challenges.py`, `routers/nutrition.py`, `routers/nutrition_meals.py`, `routers/stories.py`, `services/account_erasure_service.py`, `services/activity_adapters.py`, `services/moderation_atomic_social_media.py`, `services/official_challenge_activity.py`, `services/reward_engine.py`, and `scripts/verify_klik_meals_local.py`. The existing story migration was applied without a file edit. The verified backup is a local ignored file.

## 32. KLiK Your Meal Admin integration (2026-12-16)

- **Change and scope.** Admin UCGE only, on `uat/moderation-portal`. `src/components/admin/ucge/ChallengeFormDialog.tsx` exposes a switch for the advertised STORY filter. It sends boolean `meal_selfie: true` and omits the field when off. Typed selfie activity is optional, omitted from completion selectors, and rejected in completion AST JSON. The existing reward editor can still select it. New reward rows use zero amounts and require explicit positive Gold, Silver, or XP. Daily and cycle caps are optional positive integers. Duration, diary slot filters, and the existing `CUSTOM_RULE / PER_ACTIVITY / EVENT / PER_EVENT` controls are used as before.
- **Preview and contract.** `src/components/admin/ucge/ChallengeDetailDialog.tsx` initializes the optional selfie to zero for the first and added preview days. The Admin can enter a qualifying selfie in the simulation. Existing preview represents activity totals by day and is not a ledger or multi-event cap test. `src/services/ucge-types.ts` types the existing `running_rewards_publishable` response, with the existing deny-by-default handling for an absent flag. `src/test/ucge-admin.test.tsx` exercises both reward definitions, cap/denomination payloads, dynamic duration and slot, boolean enable/disable round trip, completion rejection, draft create/edit, validation, preview with and without selfie, and publish. Existing Running reward regression passes.
- **Changes excluded.** No backend or Flutter code changes, live API mutation, database access, migrations, deployment, layout redesign, or generated reward definitions. Existing Admin edits were preserved. Reversal is code-only by reverting the KLiK hunks in the four named Admin files and removing this note. Do not reset the pre-existing Admin hunks. No schema, data, or assets to restore.
- **Evidence and blockers.** `vitest run src/test/ucge-admin.test.tsx` passed **32/32** using mocked service responses. App TypeScript compilation (`tsc --noEmit -p tsconfig.app.json --composite false --incremental false`) still reports 23 diagnostics in files untouched this turn, including the existing `RuleAstBuilder.tsx` target-property error. No diagnostics were reported in the four changed Admin files. Git whitespace check passed. Live draft and publish operations were not run because they write to the database.

## 33. OTP Authentication Performance Investigation (2026-12-16 — Closed Without Implementation)

- **Scope & baseline.** Inspected `c:\aws_Local_testing\backend` on `local-testing` @ `244d945e04eb3c13aebfa2d115a31e3baddf3d03` (running `uvicorn :8000` on `TRIBE` / `192.168.1.13`; `backend-auth-uat` auth modules are byte-identical; no remote SSH access to verify a separate PC 2). Read-only investigation only; **closed without implementation**. All existing authentication and account-security checks are preserved; zero changes were made to application source code, authentication configuration, database schema, or production infrastructure.
- **Measured local read-only execution times (`healthtribe @ ::1:5432`, 10 runs after warmup, `readonly=True` + `ROLLBACK`):**
  - Unpooled `psycopg2.connect()` + `close()` (`repositories/profiles.py:_get_connection`): **37.19 ms** median.
  - Canonical owner resolution (RO SQL equiv): **42.20 ms** median (executed twice in `custom_auth` proof mode).
  - Cognito provisioning existing-user DB path (2 unpooled connections): **91.86 ms** median (executed twice).
  - Identity mapping lookup (`_mapped_identity` RO equiv): **51.47 ms** median (executed twice: `verify_login_otp` and `issue_mobile_otp_session`).
  - Profile + role retrieval: **149.57 ms** median (`_matching_mobile_profiles` **38.59 ms**, `_fetch_roles` **113.58 ms** including `get_linked_user_ids` **74.34 ms**).
  - Local JWT issuance (`issue_local_tokens`): **3.08 ms** median.
  - Duplicate DB overhead in `custom_auth` proof mode: **~134 ms** median (`42.20 ms` + `91.86 ms`).
  - Unverified live stages (excluded under read-only constraints): MSG91 `verify_otp`, DB writes (`claim_verify`, `finalize_verified`, `_claim_and_bind`), and actual production AWS Cognito latency (`admin_get_user`, `initiate_auth`, `respond_to_auth_challenge`, JWKS fetch).
- **Key findings.** Local JWT authentication (`core/auth_deps.py` and `local_auth_enabled() and not cognito_configured()` OTP path) does not execute duplicate Cognito provisioning. Removing repeated canonical owner resolution introduces an `account_lifecycle` validation risk because `find_canonical_cognito_mapping` does not re-check `account_lifecycle.status`.
- **Deferred performance optimization candidates:**
  1. PostgreSQL connection pooling (`repositories/profiles.py:_get_connection`).
  2. Duplicate Cognito provisioning (`services/otp_login_service.py` + `services/mobile_cognito_provisioning.py:reserve_mobile_owner` returning existing `sub` in one connection).
  3. Repeated identity lookups (`_mapped_identity` and `get_linked_user_ids`).
  4. JWKS caching (`services/cognito_auth.py:validate_cognito_access_token` reusing `PyJWKClient`).


---

## 34. Shopify Integration M1 Core Schema Migration (2026-12-17)

- **Target & Backup (`healthtribe @ ::1/128:5432`, PostgreSQL `17.11`):** Verified canonical tables (`profiles=47`, `commerce_sellers=2`, `commerce_skus=9`, `commerce_seller_listings=6`, `commerce_orders=0`) and zero pre-existing `commerce_integration_*` objects. Created and verified `pg_dump -Fc` backup at `backups/healthtribe_pre_shopify_m1_20261217.dump` (`1,440,548` bytes, SHA-256 `abe61b5ecdc4a787cdfaa1b57db280d43068ab1e285d4d2324cd388592244f0b`, `2,286` `pg_restore --list` entries).
- **Applied Migration (`migrations/sql/20261217_01_commerce_integration_m1_core.sql`):** Executed twice via `psql -X --single-transaction -v ON_ERROR_STOP=1` (initial apply + non-destructive idempotency pass, both exit `0`). Created 9 additive `public.commerce_integration_*` tables (`role_grants`, `connections`, `credentials`, `oauth_sessions`, `catalogue_jobs`, `catalogue_stage`, `catalogue_items`, `mappings`, `audit_log`), 17 foreign keys, 9 PKs, 5 unique constraints, 45 check constraints, 30 indexes, and 4 enabled PL/pgSQL triggers (`trg_ci_role_grants_prevent_escalation`, `trg_ci_connections_preserve_history`, `trg_ci_mappings_check_listing_owner`, `trg_ci_audit_log_immutable`).
- **Verification & Safety:** `tests.test_commerce_integration_m1_schema` ran 7/7 static checks (2 `healthtribe_test`-gated rollback/DB tests excluded/skipped; rollback DDL not executed on `healthtribe`). An outer-rolled-back transactional test run passed **35/35** constraint, FK, unique-index, anti-escalation, and trigger assertions, leaving `0` rows in all 9 M1 tables and canonical counts unchanged. No M2–M4 migrations, `healthtribe_test` access, canonical schema changes, or live calls were performed.


## 35. Shopify Integration M1 PostgreSQL Repositories (2026-12-17)

- **Added `repositories/commerce_integration_m1.py`:** Implements M1 PostgreSQL adapters (`PgPartnerRepository`, `PgMasterData`, `PgRoleGrantRepository`, `PgM1IntegrationRepository`, `PgMerchantCredentialStore`) using `psycopg2`, `RealDictCursor`, `run_in_threadpool`, and injected-connection `SAVEPOINT` support without `sys.path` hacks or canonical table edits. Reuses `_ACTIVE_CATEGORY_TREE_CTE` and `_ELIGIBLE_LISTING_WHERE` (`repositories/commerce_catalog.py`), enforces `commerce_integration_role_grants` single-partner isolation + anti-escalation + team assignee validation, preserves historical `DRAINING` connections, and supports `MultiFernet` + CAS `token_version` + refresh leases (`claim_route`/`release_route` raise `NotImplementedError` until M2).
- **Added & Verified `tests/test_commerce_integration_m1_repository.py`:** **4/4 PASS** (`0.627s` combined with `7` static schema checks, `2` `healthtribe_test`-gated tests skipped) inside rolled-back transactions on local `healthtribe` wired to real `RegistrationService`, `Phase2AService`, and `MerchantOAuth`. Verified `0` leftover rows across all 9 `commerce_integration_*` tables and unchanged canonical counts (`profiles=47`, `commerce_sellers=2`, `commerce_skus=9`, `commerce_seller_listings=6`, `commerce_orders=0`). Offline 18-module Shopify connector suite remains **240/240 PASS** (`9.38s`; `126` `fcntl` cases blocked on Windows).


## 36. Shopify Integration M2 PostgreSQL Schema Prepared (2026-12-17, Not Applied)

- **Added M2 Migration & Rollback SQL (Not Executed):** `migrations/sql/20261217_02_commerce_integration_m2_orders_inventory.sql` and `migrations/sql/20261217_02_commerce_integration_m2_orders_inventory_rollback.sql` (strict reverse-order non-`CASCADE` drop). Covers 8 additive tables (`inventory_policies`, `inventory_observations`, `dispatch_approvals`, `dispatch_claims`, `order_routes`, `order_actions`, `operations`, `operation_recovery`) and 6 PL/pgSQL guard triggers (`fn_ci_dispatch_approvals_guard`, `fn_ci_dispatch_claims_fence_generation`, `fn_ci_order_routes_immutable_origin`, `fn_ci_order_actions_conditional_transitions`, `fn_ci_operations_conditional_transitions`, `fn_ci_op_recovery_guard`).
- **Outbox & Monetary Design:** Extending `commerce_integration_dispatch_approvals` with outbox scheduling (`dispatch_status`, `next_attempt_at`, `lease_owner`, `lease_until`, `fencing_token`, partial `READY` index) supports atomic pairing with `finalize_checkout` without a 9th table. Uses `bigint` paise + `numeric(14, 2)` parity (zero floats) and preserves `pricing_basis = 'UNSET'` until the multi-seller discount/coin/fee split policy is approved. Strictly blocks blind retries out of `UNCERTAIN` / `UNCERTAIN_HALTED`.
- **Verification:** Added `tests/test_commerce_integration_m2_schema.py` and scoped M1/M2 duplicate-table checks to each migration's own table list (M1 SQL untouched). Offline run (`HT_RUN_M1_PG_TESTS` / `HT_RUN_M2_PG_TESTS` unset): **14 passed, 3 skipped, 0 failed** (`0.149s`, zero DB connections). Stopped for migration approval.


## 37. Shopify Integration M2 PostgreSQL Migration & Verification (2026-12-17)

- **Hardened & Applied M2 (`healthtribe @ ::1/128:5432`, PostgreSQL `17.11`):** Added 6 M2-only DDL guards (`chk_ci_dispatch_approvals_pricing_before_dispatch` blocking `UNSET` pricing from `READY`/`CLAIMED`, `chk_ci_dispatch_approvals_claimed_fencing`, active lease-theft + refund/return ownership checks in `fn_ci_dispatch_approvals_guard`, `chk_ci_dispatch_claims_lease_future`, provider/`claim_id` guards in `fn_ci_order_routes_immutable_origin`, refund/return ownership in `fn_ci_order_actions_conditional_transitions`, and `operation_type` parity in `fn_ci_op_recovery_guard`).
- **Backup & Single-Transaction Apply:** Created and verified `backups/healthtribe_pre_shopify_m2_20261217.dump` (`1,486,300` bytes, SHA-256 `658979e11a45f93e9b2196ad3f92eb84e56c4dbbb3ede9ee53435e2c1a94ede3`, `2,361` `pg_restore --list` entries). Executed `migrations/sql/20261217_02_commerce_integration_m2_orders_inventory.sql` twice via `psql -X --single-transaction -v ON_ERROR_STOP=1` (both exit `0`), confirming non-destructive idempotency without running rollback DDL.
- **Verified Objects & Tests:** Confirmed all 8 M2 tables (`17` total `commerce_integration_*` tables), 6 enabled M2 triggers/functions, 21 FKs, 8 PKs, 3 unique constraints, 62 check constraints, and 21 indexes. Offline static checks (`tests.test_commerce_integration_m2_schema` + `m1_schema`): **14 passed, 3 skipped, 0 failed**. Rolled-back transactional acceptance suite on `healthtribe`: **35/35 assertions passed**, leaving `0` rows in all 17 `commerce_integration_*` tables and unchanged canonical counts (`profiles=47`, `commerce_sellers=2`, `commerce_skus=9`, `commerce_seller_listings=6`, `commerce_checkouts=10`, `commerce_orders=0`). Dispatch remains disabled; M2 repositories and M3–M4 remain unimplemented.


## 38. Shopify Integration M2 PostgreSQL Repositories (2026-12-17)

- **Added `repositories/commerce_integration_m2.py`:** Implements M2 PostgreSQL adapters extending M1 without `sys.path` hacks or schema changes: `PgM2IntegrationRepository(PgM1IntegrationRepository)` (single shared repo identity for `OrderService.__init__`, `InventoryRepository` with transactional `listing_id` ownership verification against `(seller_id, sku_id)`, `OrderRepository`, `claim_route`/`release_route`, transactional `pg_advisory_xact_lock`, and `recover_order`), `PgDispatchApprovalRepository` (`OrderSource` + `FOR UPDATE SKIP LOCKED` outbox refusing `UNSET` pricing and `UNCERTAIN_HALTED` retries), `PgOperationLedger` (`ProtectedWriteExecutor`-compatible sync `OperationLedger` blocking blind retries out of `UNCERTAIN`), and `PgFinancialRecovery` (exact `bigint` paise + `numeric(14,2)` parity, `CANCELLATION_VERIFIED` lock, injectable M3 `incidents` port raising `NotImplementedError` when absent).
- **Added & Verified `tests/test_commerce_integration_m2_repository.py`:** Ran `tests.test_commerce_integration_m2_repository` (**5/5 PASS**), `tests.test_commerce_integration_m1_repository` (**4/4 PASS**), and static M1+M2 schema tests (**14 PASS, 3 DB-gated skipped**; `1.537s` total) on local `healthtribe` using rolled-back savepoints/transactions. Confirmed `0` leftover rows across all `17` `commerce_integration_*` tables and unchanged canonical baseline counts (`profiles=47`, `commerce_sellers=2`, `commerce_skus=9`, `commerce_seller_listings=6`, `commerce_checkouts=10`, `commerce_orders=0`, `commerce_order_items=0`, `commerce_shipments=0`, `commerce_order_refunds=0`, `commerce_order_returns=0`). Re-verified the 18 Windows-compatible offline Shopify modules (**240/240 PASS** in `9.96s`; `126` `fcntl` cases blocked on Windows). Dispatch remains disabled; M3–M4 remain unimplemented.


## 39. Shopify Integration Phase 3B.7 — Code Reuse & Duplication Review (2026-12-17)

- **Reused Core vs Adapters (Docs-Only Review):** Original connector services (`RegistrationService`, `Phase2AService`, `InventoryService`, `OrderService`, `ProtectedWriteExecutor`, `ShopifyAdapter`, `MerchantOAuth`, `MerchantOfflineAuth`) and routers are reused without rewrite, and all `17` M1+M2 PostgreSQL tables have zero redundant tables or canonical master duplication.
- **Concrete Duplication Found:** Only 4 areas duplicate connector logic due to SQLite coupling or unpackaged `connector`: (1) `PgFinancialRecovery.inspect_order_creation` / `verify_cancellation` vs `financial_recovery.py:363-530`, (2) `PgM2IntegrationRepository._recover_order_sync` vs `phase3a_recovery.py:30-84`, (3) fallback `_Default*` dataclasses/exceptions and `_sha256_json`/`_validate_shopify_gid`/`_normalize_money` vs connector helpers, and (4) `_register_recovery_in_tx` mirroring SQLite validation rules (already deduplicated internally between M2 ledger and recovery).
- **Locking, Concurrency & Packaging Gaps Before Runtime:** (1) `PgM2IntegrationRepository._recover_order_sync` omits a check for expired `commerce_integration_dispatch_claims.lease_expires_at <= now()` while `dispatch_guard = None` drops cross-HTTP `LOCK_EX` recovery mutual exclusion (HIGH); (2) `PgMerchantCredentialStore.acquire_refresh_lease` / CAS `expected_token_version` exist in M1 but are unwired in `MerchantOAuth.access_token` (`merchant_auth.py:614-662`) alongside sync DB calls on the async loop (HIGH); (3) `_mark_preflight_failed_sync(retryable=True)` (`m2.py:1764-1805`) splits check and update across two `_tx()` blocks (MEDIUM); (4) `policy`/`inventory_context`/`observation` use `_tx()` + `FOR UPDATE` on reads; and (5) `connector` lacks `pyproject.toml`/`setup.py` packaging, causing silent `_Default*` fallbacks if `backend` runs without `PYTHONPATH`. Report: `Ecom-Integration/shopify/final_docs/audit/PHASE_3B7_CODE_REUSE_REVIEW.md`.


## 40. Shopify Integration Phase 3B.8A — M2 Transaction Safety Hardening (2026-12-17)

- **Targeted M2 Hardening (`repositories/commerce_integration_m2.py`):**
  - `_finish_order_sync` (`L931-L993`): tightened owned-claim `DELETE` to require full `(claim_id, connection_id, seller_id, generation, operation_id)` fencing match.
  - `_recover_order_sync` (`L1246-L1456`): locks `commerce_integration_dispatch_claims` `FOR UPDATE` inside `_tx()`, validates ownership/generation parity, blocks recovery with `Conflict` while `lease_expires_at > now_dt`, updates `order_routes` conditionally on `status = raw["status"]`, deletes only expired owned claims (`lease_expires_at <= now_dt`), and preserves late `UNCERTAIN -> SUCCEEDED` reconciliation (`retry_allowed=False`).
  - `PgDispatchApprovalRepository._mark_preflight_failed_sync` (`L1798-L1895`): merged `_advisory_order_lock`, `order_routes`/`order_actions`/`operations` existence checks, and fenced `CLAIMED -> READY` `UPDATE` into one `_tx()` call.
  - `PgFinancialRecovery.save_evidence` (`L2448-L2479`): blocks stale `NOT_FOUND` overwrites once `recovery_status = 'MATCH_FOUND'`.
- **Verification (`healthtribe`):** `tests.test_commerce_integration_m2_repository` (**7/7 PASS** rolling back all fixtures, covering active-claim blocking, stale-worker rejection, late reconciliation, single-`_tx()` preflight retry, and `fencing_token` checks), `tests.test_commerce_integration_m1_repository` (**4/4 PASS**), static M1+M2 schema tests (**14 PASS, 3 DB-gated skipped**; `2.147s` total), `0` leftover rows across all `17` `commerce_integration_*` tables, unchanged canonical counts, and **240/240 PASS** (`11.97s`) across the 18 Windows-compatible Shopify modules (`126` `fcntl` cases blocked on Windows). No schema changes, live dispatch, or M3–M4 work performed. Report: `Ecom-Integration/shopify/final_docs/audit/PHASE_3B8A_TRANSACTION_HARDENING_REPORT.md`.


## 41. Shopify Integration Phase 3B.8B — OAuth Safety & Connector Packaging (2026-12-17)

- **Packaged & Installed Connector:** Added `Ecom-Integration/shopify/pyproject.toml` and `setup.py`; installed `healthtribe-shopify-connector==0.1.0` locally into `backend/.venv` (`pip install --no-build-isolation --no-deps --no-use-pep517`) with zero external dependencies and clean removal of transient build/egg-info artifacts. Removed all `_Default*` fallback types and duplicated `_validate_shopify_gid` from `repositories/commerce_integration_m1.py` and `m2.py` in favor of direct canonical `connector.*` imports.
- **Distributed OAuth Refresh & Ambiguous Guard:** Added `load_with_meta`, lease-fenced CAS `save(..., lease_owner=...)`, `mark_refresh_ambiguous`, and `revoke_credentials` on `PgMerchantCredentialStore`, and wired `MerchantOAuth` (`connector/merchant_auth.py`) with `_store_call` (`asyncio.to_thread` when `_conn is None`), distributed lease fencing, CAS retry protection, and ambiguous-failure lock while preserving SQLite standalone mode.
- **Verification (Checkpoint A):** Removed `SHOPIFY_DIR` `sys.path` hacks from M1/M2 repository tests and added `test_05_distributed_oauth_refresh_lease_cas_and_ambiguous_rotation`; `m1_repository` (**5/5 PASS**) + `m2_repository` (**7/7 PASS**) + static M1/M2 schema (**14 PASS, 3 DB-gated skipped**) passed in `2.138s`, and native `connector` import without `PYTHONPATH` verified (`PHASE_3B8B_OAUTH_PACKAGING_REPORT.md`).


## 42. Shopify Integration Phase B — M3 Webhooks, Projections & Incidents (2026-12-17)

- **Backup & Atomic Migration (`healthtribe @ ::1/128:5432`, PostgreSQL `17.11`):** Created & verified `pg_dump -Fc` backup `backups/healthtribe_pre_shopify_m3_20261217.dump` (`1,542,945` bytes, SHA-256 `0ea86cced36e3350c2f40910a201dc3413b1bbb530f7f5181cf79e9e2e0ec615`, `2,431` entries). Applied `migrations/sql/20261217_03_commerce_integration_m3_webhooks_incidents.sql` twice via `psql -X --single-transaction -v ON_ERROR_STOP=1` (`PASS1=0`, `PASS2=0`), creating 7 M3 tables (`24` total `commerce_integration_*` tables: `webhook_events`, `processed_events`, `inventory_projections`, `lifecycle_events`, `lifecycle_projections`, `incidents`, `incident_actions`), `5` enabled triggers, `12` FKs, `7` PKs, `2` UQs, `51` CHECKs, and `19` indexes (rollback SQL unused).
- **Implemented `repositories/commerce_integration_m3.py` & `tests/test_commerce_integration_m3_repository.py`:** `PgWebhookInboxRepository` (default `ingress_enabled=False`, HMAC/tenant check, `FOR UPDATE SKIP LOCKED` + `fencing_token` claims, backoff/`DEAD_LETTER`, payload TTL purge, inventory projections + M2 watermark port, atomic `app/uninstalled` -> `DRAINING` + credential revocation + `CRITICAL` `TECHNICAL` incident), `PgLifecycleProjectionRepository`, `PgIncidentRepository` (wired into M2 `PgFinancialRecovery`), and `PgIncidentRecoveryRepository`.
- **Verified All M1+M2+M3 Suites:** `m3_repository` (**6/6 PASS**), `m2_repository` (**7/7 PASS**), `m1_repository` (**5/5 PASS**), static `m1_schema`/`m2_schema`/`m3_schema` (**20/20 PASS, 4 DB-gated skipped**; `3.057s` total); **0** leftover rows across all `24` `commerce_integration_*` tables; unchanged canonical counts (`profiles=47`, `commerce_sellers=2`, `commerce_skus=9`, `commerce_seller_listings=6`, `commerce_checkouts=10`, `commerce_orders=0`); offline 18 Shopify connector modules **240/240 PASS** (`10.06s`; `126` `fcntl` cases blocked on Windows). Report: `Ecom-Integration/shopify/final_docs/audit/PHASE_3B9_OAUTH_PACKAGING_M3_REPORT.md`.


## 43. Shopify Integration Phase C (Checkpoint A) — M4 Trail, Monitoring & Schedules (2026-12-17)

- **Backup & Atomic Migration (`healthtribe @ ::1/128:5432`, PostgreSQL `17.11`):** Created & verified `pg_dump -Fc` backup `backups/healthtribe_pre_shopify_m4_20261217.dump` (`1,587,304` bytes, SHA-256 `6be8d432f21bdc0212921acb03df163539b266d0ce7f785e435a5091deaa1d95`, `2,490` entries). Applied `migrations/sql/20261217_04_commerce_integration_m4_trail_schedules.sql` twice via `psql -X --single-transaction -v ON_ERROR_STOP=1` (`PASS1=0`, `PASS2=0`), creating 2 M4 tables (`26` total `commerce_integration_*` tables: `api_trail`, `schedules`), `2` triggers, `25` constraints, and `9` indexes (rollback SQL unused).
- **Implemented `repositories/commerce_integration_m4.py` & `tests/test_commerce_integration_m4_repository.py`:** `PgApiTrailRepository` (gzipped redacted payloads, 30d/90d retention, logical quota, append-only + expired-only purge), `PgMonitoringStore` (canonical `MonitoringRepository` adapter across M1–M4 tables with strict `seller_id` scoping and `/monitoring/` self-exclusion), and `PgAutomationScheduler` (durable `FOR UPDATE SKIP LOCKED` + `fencing_token` schedules, exponential backoff, explicit controlled `tick()` without automatic background calls).
- **Verification (Checkpoint A):** `tests.test_commerce_integration_m4_schema` (**6 static PASS, 1 DB-gated skipped**) + `tests.test_commerce_integration_m4_repository` (**4/4 PASS** rolled-back on `healthtribe`) in `0.776s` (`PHASE_3B10_M4_MONITORING_REPORT.md`). Proceeding to Part B (FastAPI Host Composition).


## 44. Shopify Integration Phase C (Checkpoint B) — FastAPI Host Composition (2026-12-17)

- **Connector Package Parity & Composition Root:** Confirmed `38/38` installed `connector/*.py` files in `backend/.venv` match `Ecom-Integration/shopify/connector/` (`diff=[]`). Added `routers/commerce_shopify.py` composing M1–M4 PG repositories, canonical services (`Phase2AService`, `InventoryService`, `OrderService`, `MonitoringService`), seller-scoped `AdminPrincipal` grant auth (`PgRoleGrantRepository`), `TrailMiddleware`, and `create_admin_router`, mounted conditionally in `main.py` (`mount_shopify_integration(app)`).
- **Independent Feature Gates (All `0` / Disabled by Default):** `HT_SHOPIFY_INTEGRATION_ENABLED=0` (default `main.app` mounts `0` `/api/v1/integration/*` routes), `HT_SHOPIFY_WRITE_ENABLED=0` (`dispatch`/`cancel`/`refunds`/`returns` return `409`), and `HT_SHOPIFY_WEBHOOK_INGRESS_ENABLED=0` (`0` public webhook routes). Live providers and OAuth default fail-closed (`409`) offline unless mock providers are injected.
- **Full Verification:** Added `tests/test_commerce_integration_host_http.py` (`42` OpenAPI paths / `49` HTTP operations when enabled; `401`/`403` RBAC + cross-seller denial; mocked onboarding/catalogue/SKU mapping/inventory; disabled writes; monitoring + `TrailMiddleware` attribution/redaction/isolation). Unified M1–M4 + HTTP run (`56` total: **51 PASS, 5 DB-gated skipped, 0 failed** in `8.918s`); 18 Windows-compatible offline Shopify modules **240/240 PASS** (`9.90s`; `126` `fcntl` cases blocked); `healthtribe` readonly check confirmed `26` `commerce_integration_*` tables all with `0` rows and unchanged canonical counts (`profiles=47`, `commerce_sellers=2`, `commerce_skus=9`, `commerce_seller_listings=6`, `commerce_checkouts=10`, `commerce_orders=0`). Report: `Ecom-Integration/shopify/final_docs/audit/PHASE_3C_M4_HOST_COMPOSITION_REPORT.md`.


## 45. Shopify Integration Phase D (Checkpoint A) — Checkout Finalization & Order Dispatch (2026-12-17)

- **Added `services/commerce_shopify_orders.py` & Hooked `_finalize_locked_checkout_in_cur` (`repositories/commerce_orders.py`):** Atomically splits eligible `PARTNER` Shopify items by `seller_id` into `commerce_integration_dispatch_approvals` within the paid-order transaction without duplicating `commerce_orders` or payment rows. When integration is disabled (`HT_SHOPIFY_INTEGRATION_ENABLED=0`), checkout runs untouched with zero integration queries.
- **Pricing & Concurrency Safety:** Unresolved multi-seller discount/coin/fee allocations remain strictly fail-closed (`pricing_basis='UNSET'`, `approved_amount_paise=NULL`, `dispatch_status='PENDING_APPROVAL'`); `ShopifyDispatchWorker.run_once` executes only on explicit offline invocation with `allow_writes`, respects fenced leases, halts uncertain provider timeouts into `UNCERTAIN_HALTED`, blocks recovery on active unexpired claims, and reconciles `MATCH_FOUND` evidence into `SUCCEEDED` (`retry_allowed=False`).
- **Verification (Checkpoint A):** `tests.test_commerce_integration_order_dispatch` **5/5 PASS** (`1.235s` rolled-back on `healthtribe`; report: `Ecom-Integration/shopify/final_docs/audit/PHASE_3D1_CHECKOUT_DISPATCH_REPORT.md`). Proceeding to Part B (Shipment Projections & After-Sales).


## 46. Shopify Integration Phase D (Checkpoint B) — Shipment Sync & After-Sales Coordination (2026-12-17)

- **Extended `services/commerce_shopify_orders.py` & Hooked `repositories/commerce_orders.py`:**
  - Added `ShopifyFulfilmentSyncService` bridging fenced Shopify webhooks (`PgWebhookInboxRepository`), `ShopifyEventNormalizer`, `PgLifecycleProjectionRepository`, and canonical `commerce_shipments` / `commerce_orders` (partial fulfilments map to `PACKED` without prematurely shipping; parent `commerce_orders` advances only when all seller shipments reach rank; cross-seller/unknown external orders route to `RECONCILE`; duplicates/stale events stay idempotent).
  - Hooked `_cancel_locked_order_in_cur` and extracted `_update_order_return_phase1_in_cur` in `update_order_return_admin` (preserving Razorpay refund authority verbatim): pre-dispatch cancellations cancel `DISPATCH` approvals (`CANCELLED`), post-dispatch cancellations enqueue `CANCEL` (`refund=false`, works on `ACTIVE` and `DRAINING` pinned routes), and returns enqueue `RETURN` before `REFUND` (`+1ms` ordering respecting single-pending-action M2 constraint) with duplicate refund protection and `UNCERTAIN_HALTED` isolation.
- **Verification (Checkpoint B):** Added `tests/test_commerce_integration_after_sales.py` (**5/5 PASS**; `test_04` `10/10` deterministic). Full backend M1–M4 + HTTP + dispatch + after-sales suite: **66 run — 61 PASS, 5 DB-gated skipped, 0 failed** (`11.704s` rolled-back on `healthtribe`); 18 Windows-compatible Shopify modules: **240/240 PASS** (`10.90s`; `126` `fcntl` cases Windows-blocked); `0` leftover rows across all `26` `commerce_integration_*` tables; unchanged canonical counts (`profiles=47`, `commerce_sellers=2`, `commerce_skus=9`, `commerce_seller_listings=6`, `commerce_checkouts=10`, `commerce_orders=0`). Report: `Ecom-Integration/shopify/final_docs/audit/PHASE_3D_CHECKOUT_DISPATCH_AFTERSALES_REPORT.md`.



## 47. Shopify Integration Phase E — Final Runtime Wiring & Offline HTTP Acceptance (2026-12-17)

- **Environment-Gated Provider & OAuth Factories ([`routers/commerce_shopify.py`](file:///C:/aws_Local_testing/backend/routers/commerce_shopify.py)):** Added `is_shopify_live_providers_enabled()` (`HT_SHOPIFY_LIVE_PROVIDERS_ENABLED="0"`), `resolve_webhook_secret_topology()` (`HT_SHOPIFY_WEBHOOK_SECRET_TOPOLOGY=""`, `"APP_SHARED_SECRET"` + `HT_SHOPIFY_WEBHOOK_SECRET` or `None` fail-closed), `build_shopify_oauth_from_env(...)`, `build_shopify_read_provider_factory(...)`, and `build_shopify_order_provider_factory(...)`. Wired `PgOperationLedger` & `PgFinancialRecovery(incidents=incidents)` into `build_shopify_integration_bundle(...)` with injectable `http_transport` (`httpx.MockTransport` offline) and upgraded `_build_webhook_ingress_router` (`POST /api/commerce/webhooks/shopify`: `503` fail-closed without approved topology, `413` over `MAX_WEBHOOK_BODY_BYTES`, `400` missing headers, `401` bad HMAC, `403` unknown/inactive shop, `200` strict shop-bound + deduplicated).
- **Safe Supersede & Explicit Return/Refund + External Line Binding ([`repositories/commerce_integration_m2.py`](file:///C:/aws_Local_testing/backend/repositories/commerce_integration_m2.py), [`services/commerce_shopify_orders.py`](file:///C:/aws_Local_testing/backend/services/commerce_shopify_orders.py)):** Added `PgDispatchApprovalRepository.supersede_pending_approval` (preserving historical `CANCELLED`/`SUPERSEDED_BY_APPROVED_REVISION` rows without mutating immutable columns and inserting `#r<n>` revisions), `_begin_action_sync` canonical refund/return FK inheritance, `ShopifyDispatchWorker._check_refund_return_dependency` (enforcing `RETURN -> REFUND` dependency outside `_ro()` cursors regardless of `next_attempt_at`), and `resolve_shopify_external_line_binding` / `bind_return_and_refund_approvals_from_hydrated` (enforcing `SUCCEEDED` route, `test=True`, `HT-TEST-<order_key>`, `commerce_order_items` ownership & quantity, unique variant/LineItem/FulfillmentLineItem GIDs).
- **Verification & Deliverables (`healthtribe @ ::1/128`, PostgreSQL `17.11`):** Added `tests/test_commerce_integration_offline_acceptance.py` (**6/6 PASS** in `2.376s` rolled-back using savepoint proxy `_RolledBackConnectionProxy`, `MockShopifyGraphQLTransport`, and mocked Razorpay helpers). Full 12-module backend integration suite: **72 run (`67 PASS`, `5` DB-gated schema tests skipped, `0` failed) in `13.578s`**. Offline 18-module Shopify `pytest` suite under CPython audit hook: **240 passed, 0 failed in `10.07s`** (`126` `fcntl` cases blocked on Windows). Confirmed `0` leftover rows across all `26` `commerce_integration_*` tables, unchanged canonical counts (`profiles=47`, `commerce_sellers=2`, `commerce_skus=9`, `commerce_seller_listings=6`, `commerce_checkouts=10`, `commerce_orders=0`), and `38/38` package parity (`diffs=[]`). Created `Ecom-Integration/shopify/final_docs/audit/SHOPIFY_LIVE_ACCEPTANCE_RUNBOOK.md` and `PHASE_3E_FINAL_OFFLINE_ACCEPTANCE_REPORT.md`; stopped before live acceptance.



## 48. Shopify Integration Phase F — Live Acceptance Readiness (2026-12-17)

- **Environment & Credential Audit (Zero Secrets Exposed):** `main.py` calls `load_backend_env()` (`core/config.py:5-18`) before `mount_shopify_integration(app)`. Both process env and `backend/.env` (`30` keys present) currently contain **0** `HT_SHOPIFY_*` / `SHOPIFY_*` keys (`backend/.env.local`, `.env.example`, and `Ecom-Integration/**/.env*` are absent); `shopify/shopify_config.py` is macOS Keychain-only (`security find-generic-password`). Missing names: `HT_SHOPIFY_CLIENT_ID`, `HT_SHOPIFY_CLIENT_SECRET` (read-only dev-store probe); `HT_SHOPIFY_PUBLIC_BASE_URL`, `HT_SHOPIFY_REQUIRED_SCOPES`, `HT_SHOPIFY_CREDENTIAL_KEYS` (later `MerchantOAuth` + Fernet store only); gates `HT_SHOPIFY_*` and `HT_SHOPIFY_WEBHOOK_SECRET_TOPOLOGY` / `HT_SHOPIFY_WEBHOOK_SECRET` remain unset (`0` / `None` fail-closed).
- **Approved Dev Store & Read-Only Probe Mutation Safety:** Approved store `earthed-soul.myshopify.com`, Admin API `2026-10` (`shopify_config.py`, `final_live_read.py`); live installation/scopes remain **UNVERIFIED** (0 live calls). Verified `final_live_read` offline under `sys.addaudithook`: `9` queries in `allowed_queries()`, `all start with 'query': True`, `any contain 'mutation': False`; `ReadOnlyTransport` hard-denies non-`POST`, non-`earthed-soul.myshopify.com`, non-allowlisted queries, and imports zero DB/payment/write modules (`live_business_mutations: 0`). Note `final_live_read.py` CLI gates on Python `3.9` + Keychain, so Windows Python `3.10.11` read-only execution must invoke `final_live_read.probe(client_id, client_secret)` directly from process env.
- **Webhook Tenant Binding & Guards Audit (Ingress Disabled):** Verified `HT_SHOPIFY_WEBHOOK_INGRESS_ENABLED=0` / unset `HT_SHOPIFY_WEBHOOK_SECRET_TOPOLOGY` fail closed (`503`), bad HMAC -> `401`, unknown/inactive shop -> `403`, and body tenant spoofs ignored (`commerce_integration_m3.py`). Static inspection flagged four residual gaps blocking webhook activation: under `APP_SHARED_SECRET`, `ingest_webhook_sync` does not bind `X-Shopify-Shop-Domain` or `X-Shopify-Topic` into the raw-body HMAC (`commerce_integration_m3.py:199-227`), enforces no ingress topic allowlist, `_handle_app_uninstalled_sync` (`L692-739`) does not confirm `myshopify_domain` or API state before `DRAINING`, and `_process_inventory_event_sync` (`L534-600`) lacks API hydration. Write guards (`HT_SHOPIFY_WRITE_ENABLED=0`, `ShopifyOrderWriter.test_mode=True`, `gateway == "Health Tribe Test"`, `HT-TEST-*`), `38/38` package parity (`diffs=[]`), multi-seller `PENDING_APPROVAL`/`UNSET` pricing gates, and no auto-running workers remain verified. Stopped for explicit live-testing approval.



## 49. Shopify Integration Phase 3F.1 — Live Read-Only Acceptance (2026-12-17)

- **Gate & Credential Check (Zero Secrets Logged):** Confirmed `load_backend_env()` loaded `HT_SHOPIFY_CLIENT_ID` and `HT_SHOPIFY_CLIENT_SECRET` from `backend/.env`, while all integration gates remained disabled (`HT_SHOPIFY_INTEGRATION_ENABLED=false`, `HT_SHOPIFY_LIVE_PROVIDERS_ENABLED=false`, `HT_SHOPIFY_WRITE_ENABLED=false`, `HT_SHOPIFY_WEBHOOK_INGRESS_ENABLED=false`, `webhook_secret_topology_configured=false`).
- **Live Read-Only Probe Result (`final_live_read.probe` -> `earthed-soul.myshopify.com`, Admin API `2026-10`, `2026-12-17T07:44:51Z`):** Summary **`PASS_WITH_SKIPS`** (`0` FAIL, `live_business_mutations=0`, `stats: auth_calls=1, graphql_calls=6, version_confirmed=true`):
  - `store_identity_and_scope_query`: `PASS` (`granted_scope_count=173`)
  - `initial_catalogue_page`: `PASS` (`variant_count=26`, `has_next=false`)
  - `incremental_catalogue_page`: `PASS` (`variant_count=26`, `has_next=false`)
  - `locations_page`: `PASS` (`location_count=3`, `has_next=false`)
  - `location_detail`: `PASS` (`active=true`, `fulfils_online_orders=true`)
  - `inventory_variant`: `PASS` (`tracked=false`, `central_quantity_reported=true`, `location_count=1`, `complete_location_page=true`)
  - `dummy_order_reads`: `SKIP` (`No explicit test order ID supplied`)
- **Zero Side Effects (`healthtribe @ ::1/128`, `readonly=True`):** `26/26` `commerce_integration_*` tables remain at `0` rows (`NON_ZERO=[]`) and canonical baseline counts are unchanged (`profiles=47`, `commerce_sellers=2`, `commerce_skus=9`, `commerce_seller_listings=6`, `commerce_checkouts=10`, `commerce_orders=0`); zero Razorpay/AWS calls and zero application code edits executed. Stopped after Phase 3F.1.



## 50. Shopify Integration Phase 3F.2 — Webhook Security & Test-Order Readiness (2026-12-17)

- **Webhook Security Hardening ([`repositories/commerce_integration_m3.py`](file:///C:/aws_Local_testing/backend/repositories/commerce_integration_m3.py), [`routers/commerce_shopify.py`](file:///C:/aws_Local_testing/backend/routers/commerce_shopify.py)):**
  - Enforced `ALLOWED_WEBHOOK_TOPICS` allowlist (`9` supported topics) and `_validate_webhook_topic_payload` (topic/payload structural coherence + body `myshopify_domain`/`domain`/`shop_domain`/`shop` match) across `ingest_webhook_sync`, `_enqueue_trusted_event_sync`, and `_handle_app_uninstalled_sync`.
  - Upgraded `resolve_webhook_secret_topology()`: `APP_SHARED_SECRET` now fails closed (`None` / `503`) without `HT_SHOPIFY_WEBHOOK_ALLOWED_SHOP`, rejecting swapped-shop headers with HTTP `403`; added `PER_SHOP_SECRETS` (`HT_SHOPIFY_WEBHOOK_SECRETS_JSON`) rejecting duplicate secrets across shops and mismatched HMACs (`401`).
  - Hardened `_process_inventory_event_sync` to require owned `payload->>'external_inventory_item_id'` in `commerce_integration_catalogue_items` plus optional `verifier`, and hardened `_handle_app_uninstalled_sync` to fail closed (`RECONCILE`, preserving connection + credentials) unless `verifier(dict(ev))` independently confirms uninstall.
- **Dev-Store Tracked SKU Discovery & Controlled `HT-TEST` Wiring ([`tests/test_commerce_integration_offline_acceptance.py`](file:///C:/aws_Local_testing/backend/tests/test_commerce_integration_offline_acceptance.py), [`tests/test_commerce_integration_m3_repository.py`](file:///C:/aws_Local_testing/backend/tests/test_commerce_integration_m3_repository.py)):**
  - Read-only `ReadOnlyTransport` scan on `earthed-soul.myshopify.com` (`26` page-1 variants: `24` active, `25` tracked, `live_business_mutations=0`) identified tracked stocked sample `gid://shopify/ProductVariant/70425737166882` (`InventoryItem/72416309739554`, `central=16`, `tracked=true`, `active=true`), paired in rolled-back dry-run `test_07` with eligible `healthtribe` seller `1563c558-0993-474f-a8a8-fa5528b1473b` / listing `9d9aa420-f9db-49df-a1e2-606779adfb72` (SKU `3c2ae773-74ed-4934-8951-66f6615b6573`, `29900` paise). Verified `writes=False` blocks dispatch and `MockTransport` dry-run sends `test=true`, `HT-TEST-<sha256>`, `DECREMENT_OBEYING_POLICY`, and `Health Tribe Test` (`SUCCEEDED` route in TX). Note live Shopify dev-store `create_order` still requires partner `MerchantOAuth` (`write_orders` + HTTPS callback + token save) plus explicit live-mutation approval.
- **Verification (`healthtribe @ ::1/128`, PostgreSQL `17.11`):** `offline_acceptance` (**7/7 PASS** in `3.127s`), `m3_repository` (**6/6 PASS** in `1.147s`), full 12-module backend integration suite (**73 run: 68 PASS, 5 DB-gated skipped, 0 failed** in `13.930s`), 18 Windows-compatible Shopify connector modules under audit hook (**240 passed, 0 failed** in `10.10s`; `126` `fcntl` cases Windows-blocked), all `HT_SHOPIFY_*` gates `false` (`webhook_topology=false`), and `26/26` `commerce_integration_*` tables remain at `0` rows with unchanged canonical counts. Stopped for explicit live-mutation approval.



## 51. Shopify Integration Phase 3F.3 — OAuth Configuration Readiness (2026-12-17)

- **Callback Path Alignment & Env Verification (Zero Secrets Exposed):** Inspected `backend/.env` and confirmed `HT_SHOPIFY_CLIENT_ID`, `HT_SHOPIFY_CLIENT_SECRET`, `HT_SHOPIFY_PUBLIC_BASE_URL=https://staging.healthtribe.co.in`, `HT_SHOPIFY_API_VERSION=2026-10`, `HT_SHOPIFY_REQUIRED_SCOPES=read_products,read_inventory,read_locations,read_orders,write_orders`, valid Fernet `HT_SHOPIFY_CREDENTIAL_KEYS` (preserved untouched, not regenerated), and `HT_SHOPIFY_CREDENTIAL_KEY_VERSION` were already present, while the connector hardcoded `/api/v1/integration/oauth/shopify/callback` against Shopify's registered `https://staging.healthtribe.co.in/api/shopify/callback`. Added backwards-compatible `callback_path` + `state_cookie_path` to `MerchantOAuth` (`connector/merchant_auth.py`), dynamic cookie path in `connector/admin_api.py`, `oauth_callback_path` `METADATA_ONLY` capture in `TrailMiddleware` (`connector/api_trail.py`), refreshed `healthtribe-shopify-connector==0.1.0` in `backend/.venv` (`38/38` files, `diffs=[]`), added `HT_SHOPIFY_OAUTH_CALLBACK_PATH=/api/shopify/callback` to `backend/.env`, and wired `_build_oauth_callback_router` (`GET /api/shopify/callback`) + `HT_SHOPIFY_OAUTH_CALLBACK_PATH` parsing in [`routers/commerce_shopify.py`](file:///C:/aws_Local_testing/backend/routers/commerce_shopify.py).
- **Offline OAuth & `HT-TEST` Acceptance (`test_08`):** Verified `load_backend_env()` + `build_shopify_oauth_from_env(force_enable=True)` parses the real `backend/.env` config with all 4 gates still `False`, and verified full offline HTTP OAuth (`/authorize` -> `/oauth/shopify/start` `302` with `redirect_uri=https://staging.healthtribe.co.in/api/shopify/callback` and `Path=/api/shopify/callback` `HttpOnly; Secure; SameSite=lax` cookie -> `400` negative HMAC/cookie checks -> `200` `/api/shopify/callback` via `MockTransport` -> encrypted credential persistence + `METADATA_ONLY` trail -> `VERIFY`/`ACTIVATE`/`sync`/`SKU` mapping -> `writes=False` block + `HT-TEST` dry-run `SUCCEEDED` route).
- **Full Verification & Blockers:** `offline_acceptance` **8/8 PASS**; 12-module backend integration suite **74 run (`69 PASS`, `5` DB-gated skipped, `0` failed in `15.826s`)**; 18 Windows-compatible Shopify connector modules under audit hook **240 passed, 0 failed in `10.22s`** (`126` `fcntl` cases Windows-blocked); all `HT_SHOPIFY_*` gates `false`; `healthtribe` `26/26` `commerce_integration_*` tables have `0` rows and unchanged canonical counts. Remaining blockers before live OAuth / test-order execution: browser redirect points to `https://staging.healthtribe.co.in/api/shopify/callback` (unreachable from local laptop until staging deploy or registered HTTPS tunnel callback + live Shopify approval), optional after-sales return scopes (`read_fulfillments`, `read_returns`, `write_returns`) not yet in `HT_SHOPIFY_REQUIRED_SCOPES`, and `HT_SHOPIFY_WRITE_ENABLED` / `HT_SHOPIFY_WEBHOOK_INGRESS_ENABLED` remain disabled. Stopped.



## 52. Shopify Integration Phase 3F.4 (Checkpoint 1) — Backup, Restricted OAuth Listener & Tunnel Blocker (2026-12-17)

- **Backup Created & Verified (`healthtribe @ ::1/128`):** `pg_dump -Fc` saved `backend/backups/healthtribe_pre_shopify_oauth_20261217.dump` (`1,784,835` bytes, `2,871` `pg_restore --list` entries, SHA-256 `51f49f52f4b7c20fdbf77071b82269c644e45c30e886694ec6ccf3748ac0eac7`). Zero DB rows modified (`26/26` `commerce_integration_*` tables remain at `0` rows).
- **OAuth-Only Listener Implemented & Verified on `127.0.0.1:8001` ([`routers/commerce_shopify.py`](file:///C:/aws_Local_testing/backend/routers/commerce_shopify.py)):** Added `build_shopify_oauth_only_app` and `oauth_only_asgi_app` (with optional `public_base_url` override keeping `backend/.env` untouched), exposing ONLY `GET /api/v1/integration/oauth/shopify/start` (single-use `INVITE` ticket -> `302` + `HttpOnly; Secure; SameSite=lax` cookie) and `GET /api/shopify/callback`, wrapped by `TrailMiddleware`. Live localhost `uvicorn` probe on `127.0.0.1:8001` confirmed **`404`** on `/health`, `/docs`, `/redoc`, `/openapi.json`, `/api/commerce/orders`, `/api/commerce/webhooks/shopify`, `/api/v1/integration/partners/.../integrations`, and `/authorize` (listener cleanly stopped afterward), while `test_09_oauth_only_app_restricts_routes_strictly` (**9/9 PASS** in `offline_acceptance`, `4.991s`) verified single-use invite replay blocking and `400` rejections on invalid OAuth requests.
- **Full Regression After Edits:** 12-module backend integration suite **75 run (`70 PASS`, `5` DB-gated skipped, `0` failed in `20.881s`)**; 18 Windows-compatible Shopify connector modules under audit hook **240 passed, 0 failed in `11.43s`** (`126` `fcntl` cases Windows-blocked); all `HT_SHOPIFY_*` gates remain `false` / unset.
- **Blocker (Stopped Before Tunnel Launch):** Official `Cloudflare.cloudflared` (`2026.12.1`, WiX MSI `cloudflared-windows-amd64.msi`) downloaded and hash-verified via `winget`, but installation stalled in `msiexec` (`PIDs 10176, 10488`) awaiting Windows UAC/administrator elevation unavailable to this unelevated shell. Cannot start `cloudflared` or obtain the temporary `https://<subdomain>.trycloudflare.com/api/shopify/callback` URL until `cloudflared` is installed with administrator approval (or an alternative user-installed binary/tunnel is approved).



## 53. Shopify Integration Phase 3F.4 (Checkpoint 2) — Live HTTPS Tunnel & Restricted OAuth Listener Active (2026-12-17)

- **`cloudflared` Installed & Tunnel Live (`cloudflared 2026.12.1`, `bom11` QUIC):** Located `C:\Program Files (x86)\cloudflared\cloudflared.exe` and started temporary tunnel to `http://127.0.0.1:8001`, allocating HTTPS origin **`https://travelling-shapes-ltd-entry.trycloudflare.com`**.
- **Restricted `127.0.0.1:8001` Listener Bound & Verified Pre/Post-Tunnel (`PID 10024`):** Started `oauth_only_asgi_app` with child-only `HT_SHOPIFY_PUBLIC_BASE_URL=https://travelling-shapes-ltd-entry.trycloudflare.com` (`backend/.env` remains untouched at `https://staging.healthtribe.co.in`, all write/webhook gates `false`, port `8000` `PID 2648` untouched). Confirmed **`404`** across BOTH `http://127.0.0.1:8001` (pre-tunnel + post-bind) and `https://travelling-shapes-ltd-entry.trycloudflare.com` for `/health`, `/docs`, `/redoc`, `/openapi.json`, `/api/commerce/orders`, `/api/commerce/webhooks/shopify`, and `/api/v1/integration/partners/1563c558-0993-474f-a8a8-fa5528b1473b/integrations`.
- **Database State (`healthtribe @ ::1/128`, `readonly=True`):** `25/26` `commerce_integration_*` tables remain at **`0` rows** (including `connections`, `credentials`, `oauth_sessions`, `role_grants`); `commerce_integration_api_trail` recorded **`4`** `404`/`HTTP_ERROR` `METADATA_ONLY` diagnostic entries from the `/api/v1/integration/partners/...` `404` probes.
- **Exact Temporary Shopify Callback URL (Awaiting Manual Registration & Approval):** **`https://travelling-shapes-ltd-entry.trycloudflare.com/api/shopify/callback`** (keep existing `https://staging.healthtribe.co.in/api/shopify/callback` preserved). Stopped before persistent OAuth onboarding.



## 54. Shopify Integration Phase 3F.4 (Checkpoint 3) — Teardown, Client-Credentials Read Check & Controlled `HT-TEST` Preparation (2026-12-17)

- **Clean Teardown & Feature-Gate Preservation:** Stopped both temporary Checkpoint 2 daemons (`cloudflared` quick tunnel + `127.0.0.1:8001` `uvicorn` listener); confirmed `cloudflared` = `STOPPED`, port `8001` has zero listeners, port `8000` (`0.0.0.0:8000 Listen`) stays untouched, and all feature gates (`integration`, `live_providers`, `writes`, `webhook_ingress`, `webhook_topology`) remain `false`.
- **Live Read-Only Verification (`earthed-soul.myshopify.com`, `earthed-backend-sync-2`, `ClientCredentialsAuth`, Admin API `2026-10`, `ReadOnlyTransport`, `live_business_mutations=0`):** Confirmed `auth_calls=1`, `graphql_calls=3`, `version_confirmed=true`, `granted_scope_count=173` including all 5 required scopes (`read_inventory`, `read_locations`, `read_orders`, `read_products`, `write_orders` = `true`), and candidate tracked variant `gid://shopify/ProductVariant/70425737166882` (`gid://shopify/InventoryItem/72416309739554`, `active=true`, `tracked=true`, live `central=16`, `location_count=1`, Shopify catalog price `provider_price="785.95"`, zero tracked `299.00` variants in Shopify catalog — Health Tribe passes approved `priceSet` `"299.00"` `INR` per order writer contract).
- **Controlled `HT-TEST` Preparation & Offline Dry-Run (`test_10_client_credentials_standalone_ht_test_order_preparation_and_idempotency`):**
  - Paired eligible `healthtribe` seller `1563c558-0993-474f-a8a8-fa5528b1473b` / listing `9d9aa420-f9db-49df-a1e2-606779adfb72` (SKU `3c2ae773-74ed-4934-8951-66f6615b6573`, `29900` paise = `INR 299.00`) with `gid://shopify/ProductVariant/70425737166882` via `ClientCredentialsAuth` + `ShopifyReadProvider` + `ShopifyOrderProvider`.
  - Confirmed `allow_test_writes=False` refuses dispatch (`0` `CreateOrder` calls), while `allow_test_writes=True` over `MockTransport` sends `test=True`, `sourceIdentifier='HT-TEST-<sha256>'`, `quantity=1`, `priceSet=INR 299.00`, `gateway='Health Tribe Test'`, `inventoryBehaviour='DECREMENT_OBEYING_POLICY'`, validates `OrderService.read(..., "status")`, and enforces strict idempotency on replay (`0` duplicate `CreateOrder` calls).
- **Status Separation & Regressions:**
  - **Standalone Client-Credentials (`earthed-backend-sync-2`):** Ready for explicit live-execution approval (`ReadOnlyTransport` live verified; `HT-TEST` dry-run verified offline). Zero app configuration changes needed.
  - **Host Interactive `MerchantOAuth`:** Verified offline ONLY (`test_08`, `test_09`, live pre/post tunnel `404` checks); deferred cleanly without touching `earthed-backend-sync-2` callback URLs.
  - **Suite Results:** `offline_acceptance` **10/10 PASS** (`4.216s`); 12-module backend integration suite **76 run (`71 PASS`, `5` DB-gated skipped, `0` failed in `17.991s`)**; `25/26` `commerce_integration_*` tables at `0` rows (`commerce_integration_api_trail=4` unchanged from Checkpoint 2 `404` probes; `commerce_orders=0`, `commerce_checkouts=10`). Stopped for explicit approval before live `HT-TEST` execution.


## 55. Shopify Integration Phase 3F.4 (Checkpoint 4) — Pre-Mutation Product Identity, Currency & Price Mismatch Verification (2026-12-17)

- **Read-Only Live Shopify Inspection (`earthed-soul.myshopify.com`, `gid://shopify/Shop/93321625634`, `earthed-backend-sync-2`, `ClientCredentialsAuth`, Admin API `2026-10`, strict `query`-only guard, `live_business_mutations=0`):**
  - **Shop Currency:** `INR` (`enabledPresentmentCurrencies: ["INR"]`) — matches local canonical `healthtribe` `commerce_seller_listings.currency = 'INR'`, `ShopifyAdapter` (`expected_currency='INR'`), `FinancialRecovery`, and PostgreSQL `chk_ci_op_recovery_currency CHECK (expected_currency = 'INR')`. No currency mismatch.
  - **Catalogue Scope (`26` total variants across `1` page; `24` `ACTIVE`, `1` `DRAFT`, `1` `ARCHIVED`; `25` tracked, `1` untracked):** 100% Shopify standard dev-store sample products (snowboards, ski wax, gift cards). Only `3/26` variants have a non-null `sku` (`sku-untracked-1`, `sku-managed-1`, `sku-hosted-1`); `23/26` have `sku: null`.
  - **Existing Dev-Store Test Orders:** `7` prior test orders (`#1001`–`#1007`, `HT-TEST-001`–`HT-TEST-007` from 2026-12-15; `#1001`/`#1002` at `785.95 INR`).
- **Exact Canonical vs Shopify Mismatch (`healthtribe` `readonly=True` vs `earthed-soul.myshopify.com`):**
  - **Canonical `healthtribe` (`6` listings total; `5` `ACTIVE` under seller `1563c558-0993-474f-a8a8-fa5528b1473b`, `1` `DRAFT` under `9a2a817f-38f5-41ed-befa-8535a8ccfe29`; all `INR`):**
    1. `PureLeaf Herbal Infusion Collection` — `Chamomile` (`SLR8B06F-17F71C7F`, `INR 299.00`, `on_hand=1010`, `ACTIVE`)
    2. `PureLeaf Herbal Infusion Collection` — `Tulsi` (`SLR8B06F-3B55A169`, `INR 299.00`, `on_hand=1010`, `ACTIVE`)
    3. `testinfg this field is product name` — `TESTING VARIANT NAME` (`SKU-20202`, `INR 2324.00`, `on_hand=10005`, `ACTIVE`)
    4. `testing reapproval` — `fgbsfbsrb` (`SLR8B06F-16A99FB8`, `INR 222.00`, `on_hand=5`, `ACTIVE`)
    5. `test4` — `fdfdbsdfgsg` (`SLR8B06F-39EE29A5`, `INR 2323.00`, `on_hand=5`, `ACTIVE`)
    6. `Delivery Policy Test d67e22b1` — `Standard Pack` (`SLR3FB46-69967F8C`, `INR 1199.00`, `on_hand=10`, `DRAFT`)
  - **Product Identity / SKU / Price Overlap:** **Zero.** No Health Tribe product exists in `earthed-soul.myshopify.com`, `0/6` canonical SKUs match any Shopify `sku`, `commerce_integration_mappings` has `0` rows, and `0/26` Shopify variants are priced at `INR 299.00` (or any canonical price).
- **Standalone Live `HT-TEST` Execution Plan (Awaiting Explicit Approval; Zero Canonical Edits / Zero Invented Mappings):**
  - **Recommended Target Variant:** `gid://shopify/ProductVariant/70425737166882` (`The Compare at Price Snowboard` / `Default Title`, `InventoryItem/72416309739554`, `ACTIVE`, `tracked=true`, `inventoryPolicy=DENY`, `requiresShipping=true`, single active location `Shop location` `gid://shopify/Location/119863967778`, live stock `available=16, on_hand=16, committed=0`, actual Shopify catalogue price **`INR 785.95`**; already proven compatible with `orderCreate` on this store in `#1001`/`#1002` and avoids selling-plan restrictions on `Selling Plans Ski Wax`). Alternative with non-null `sku`: `gid://shopify/ProductVariant/70425737986082` (`The Multi-managed Snowboard`, `sku="sku-managed-1"`, `INR 629.95`, `available=100` across 2 locations).
  - **Execution Path & Durable Evidence:** Standalone `ShopifyAdapter.create_order` via `ClientCredentialsAuth` + `PgOperationLedger` + `PgFinancialRecovery` backed by local `healthtribe` `commerce_integration_operations` & `commerce_integration_operation_recovery` (scoped to `seller_id=1563c558-0993-474f-a8a8-fa5528b1473b`; requires zero fake `commerce_integration_connections`, zero invented `commerce_integration_mappings`, and zero canonical price edits).
  - **Order Parameters:** `sourceIdentifier='HT-TEST-3F4-001'`, `operation_id='OP-HT-TEST-3F4-001'`, `test=True`, `currency='INR'`, `taxesIncluded=True`, `quantity=1`, `priceSet=INR 785.95`, simulated transaction `gateway='Health Tribe Test'`, `test=True`, `kind='SALE'`, `status='SUCCESS'`, `inventory_behaviour='DECREMENT_OBEYING_POLICY'`, `sendReceipt=False`, `sendFulfillmentReceipt=False`.
  - **Post-Create Verification Planned Upon Approval:** Retrieve created order via `ShopifyCommerce.get_order` (verify `test=True`, `sourceIdentifier`, exact `totalPriceSet.shopMoney = 785.95 INR`, `displayFinancialStatus`), verify tracked stock decremented by `1` (`available: 16 -> 15`), replay exact same `operation_id` + payload against `PgOperationLedger` to prove `executed=False` with `0` duplicate Shopify calls, and confirm durable `commerce_integration_operations` + `commerce_integration_operation_recovery` evidence without any cancel/refund mutations. Stopped for explicit approval.


## 56. Shopify Integration Phase 3F.5 — Consolidated Safe Acceptance, Handover & Live Mutation Approval Package (2026-12-17)

- **Independent Safe Verification Executed (Zero Live Mutations / Zero Feature Gates Enabled):**
  - **Live Read-Only Probe (`final_live_read.probe` -> `earthed-soul.myshopify.com`, `2026-10`, `ReadOnlyTransport`, `live_business_mutations=0`):** `summary='PASS_WITH_SKIPS'` (`auth_calls=1`, `graphql_calls=6`, `version_confirmed=true`, `granted_scope_count=173` incl. `172` unique `accessScopes`: `read/write_orders`, `read/write_fulfillments`, `read/write_returns`, `read/write_inventory`, `read_locations`, `read_products`, `initial_catalogue_page=26`, `incremental_catalogue_page=26`, `locations_page=3`, `location_detail=active`, `inventory_variant=PASS`, `dummy_order_reads=SKIP`).
  - **Full 12-Module Backend Integration Suite (rolled-back PG on `healthtribe @ ::1/128`):** **76 run (`71 PASS`, `5` `healthtribe_test`-gated schema skips, `0` failed, `0` errors in `19.18s`)**.
  - **Offline 18-Module Shopify Connector Regression (CPython audit hook blocking external sockets/processes):** **240 passed, 0 failed in `9.82s`** (`9` `fcntl` modules / `126` cases remain Windows-blocked).
  - **Host Integrity, Parity & API Surface:** `26` `commerce_integration_*` tables (`25/26` at `0` rows; `api_trail=4`), canonical counts unchanged (`commerce_sellers=2`, `commerce_seller_listings=6`, `commerce_inventory_balances=6`, `commerce_checkouts=10`, `commerce_orders=0`, `commerce_shipments=0`), `38/38` installed `connector/*.py` parity (`diffs=[]`), all `HT_SHOPIFY_*` gates disabled (`false`), `webhook_secret_topology_none=true`, `51` OpenAPI operations across `44` paths verified in-memory.
- **API Handover & Consolidated Live Approval Package:** Saved [SHOPIFY_BACKEND_API_HANDOVER.md](file:///C:/aws_Local_testing/Ecom-Integration/shopify/final_docs/audit/SHOPIFY_BACKEND_API_HANDOVER.md). Requested single consolidated approval for max `2` live dev-store test orders on `ProductVariant/70425737166882` (`The Compare at Price Snowboard`, actual catalogue price `INR 785.95`, `available=16`, durable `PgOperationLedger` + `PgFinancialRecovery` in `healthtribe`): `HT-TEST-3F5-001` (create + get + stock decrement + idempotent replay + `orderCancel` with `restock=True, refund=True` + restock check + cancel replay) and `HT-TEST-3F5-002` (create + simulated `fulfillmentCreate` + `fulfillmentEventCreate(DELIVERED)` + `get_shipments` tracking + `returnCreate` + return replay + `refundCreate` + `get_order` `REFUNDED` + refund replay). Stopped before any live mutation.


## 57. Shopify Integration Phase 3F.6 — Approved Live `HT-TEST-3F5-001` & `HT-TEST-3F5-002` Execution & Final Regressions (2026-12-17)

- **Live Test Lifecycles Executed & Verified (`earthed-soul.myshopify.com`, `earthed-backend-sync-2`, `ClientCredentialsAuth`, Admin API `2026-10`, variant `gid://shopify/ProductVariant/70425737166882` @ `INR 785.95`, seller `1563c558-0993-474f-a8a8-fa5528b1473b`, zero real payments / physical shipments / notifications / blind retries):**
  - **`HT-TEST-3F5-001` (`#1008`, `gid://shopify/Order/19131654996002`):** `test=true`, `785.95 INR` `PAID`, stock decremented `16 -> 15`, create replay returned `{"status": "SUCCEEDED", "executed": false}` with `0` duplicate GraphQL calls; `orderCancel` (`restock=true, refund=true, notifyCustomer=false`, job `gid://shopify/Job/51df48fc-097e-48b3-a41a-5eb1236524ef`) finalized `2026-12-17T09:25:20Z` (`REFUNDED`, stock restocked `15 -> 16`); cancel replay returned `ALREADY_CANCELLED` (`executed=false`).
  - **`HT-TEST-3F5-002` (`#1009`, `gid://shopify/Order/19131655749666`):** `test=true`, `785.95 INR` `PAID` (`LineItem/51203356360738`), stock `16 -> 15`, create replay `executed=false` (`0` duplicate GraphQL calls); `fulfillmentCreate` (`Fulfillment/7468411420706`, `FulfillmentOrder/22361857392674`, `FulfillmentLineItem/18983109066786`, `notifyCustomer=false`, tracking `Other/HT-TEST-TRK-3F5-002`) + `fulfillmentEventCreate(DELIVERED)` -> `get_shipments` verified `FULFILLED`/`DELIVERED` with tracking; `create_return` (`Return/41332178978`, `notifyCustomer=false`, replay blocked `'Item not eligible for return'`); `create_refund` (`Refund/1124875730978`, `785.95 INR`, `NO_RESTOCK`, `notify=false`, `gateway='Health Tribe Test'`) -> `get_order` confirmed `REFUNDED` (`785.95`), refund replay blocked `'Refund exceeds remaining balance'`, final dev-store stock `15`.
- **Durable `healthtribe` Evidence & Baseline Verification (`readonly=True`):** Retained **`5`** `SUCCEEDED` rows in `commerce_integration_operations` (`OP-HT-TEST-3F5-001`, `-CANCEL`, `OP-HT-TEST-3F5-002`, `-RETURN`, `-REFUND`) and **`5`** `REGISTERED` rows in `commerce_integration_operation_recovery` (`expected_amount_paise=78595`, `INR`, `earthed-soul.myshopify.com`); `api_trail=4`, remaining `23` `commerce_integration_*` tables=`0`; canonical baseline counts untouched (`commerce_sellers=2`, `commerce_seller_listings=6`, `commerce_inventory_balances=6`, `commerce_checkouts=10`, `commerce_orders=0`, `commerce_shipments=0`).
- **Final Regression Suites & Gates Verified:** Updated `tearDownClass` baseline-delta checks in `tests/test_commerce_integration_m2_repository.py` and `tests/test_commerce_integration_m3_repository.py` (`_CI_TABLES` snapshot in `setUpClass`). Full 12-module backend suite: **76 run (`71 PASS`, `5` DB-gated skips, `0` failed, `0` errors in `18.647s`)**; 18-module Windows-safe Shopify connector suite under CPython audit hook: **240 passed, 0 failed in `9.75s`** (`126` `fcntl` cases remain Windows-blocked). All 4 `HT_SHOPIFY_*` gates remain `false` and `webhook_secret_topology_none=true`. Updated [SHOPIFY_BACKEND_API_HANDOVER.md](file:///C:/aws_Local_testing/Ecom-Integration/shopify/final_docs/audit/SHOPIFY_BACKEND_API_HANDOVER.md).


## 58. Shopify Integration Phase 3F.7 — Final Backend Closure & API Handover (2026-12-17)

- **Closure Verification & Documentation ([SHOPIFY_BACKEND_API_HANDOVER.md](file:///C:/aws_Local_testing/Ecom-Integration/shopify/final_docs/audit/SHOPIFY_BACKEND_API_HANDOVER.md)):**
  - Verified Git baselines (`backend` `local-testing @ e0ccb61`, `Ecom-Integration` `main @ fb6fbc5`), M1–M4 additive migrations + rollback scripts (`20261217_01`–`04`), `38/38` installed `connector/*.py` parity (`diffs=[]`), all `51` OpenAPI operations across `44` paths (params, Pydantic request/response schemas, `readers`/`operators`/`ops_dash`/`tech`/`FINANCE_ADMIN` RBAC roles, error codes, `TrailMiddleware` redaction), frontend/admin onboarding & lifecycle workflows, worker hosting requirements (`ShopifyDispatchWorker.run_once`, `ShopifyFulfilmentSyncService`, `PgAutomationScheduler.tick`), staged rollback plan, and separated commit file lists excluding `.env`, backups, DB artifacts, and virtual environments.
- **P0 Deployment Packaging Finding Recorded:** `backend/Dockerfile` (`python:3.13-slim`) installs only `backend/requirements.txt` (which currently lacks `healthtribe-shopify-connector`), while `backend/main.py:543` -> `routers/commerce_shopify.py:18-28` imports `connector.*` at top level — container builds will fail with `ModuleNotFoundError: No module named 'connector'` even when `HT_SHOPIFY_INTEGRATION_ENABLED=0` until `healthtribe-shopify-connector` is added to the container build or lazy-imported. Zero code changes or commits executed pending approval.


## 59. Shopify Integration Phase 3F.8 — Reproducible Connector Packaging Fix (`P0` Resolved) (2026-12-17)

- **Deterministic Wheel Builder & Package Metadata (`Ecom-Integration/shopify`):** Added `build-system` + runtime dependencies (`cryptography>=41.0.0`, `fastapi>=0.110.0`, `httpx>=0.27.0`, `pydantic>=2.0.0`) to `shopify/pyproject.toml` and `shopify/setup.py`, and added stdlib-only deterministic PEP 427 wheel builder `shopify/build_wheel.py`.
- **Vendored Wheel & Container Wiring (`backend`):** Built & verified byte-for-bit reproducible wheel `backend/vendor/healthtribe_shopify_connector-0.1.0-py3-none-any.whl` (`89,051` bytes, `38` `.py` modules, SHA-256 `09eef66e6c126584d97b11aa24769a82f0e58d97caf3c7fc88ce872b9cbf77e2`; identical across 2 independent builds + `--verify` `RECORD`/parity check). Updated `backend/requirements.txt` (`cryptography>=41.0.0` + `./vendor/healthtribe_shopify_connector-0.1.0-py3-none-any.whl`) and `backend/Dockerfile` (`COPY vendor/ ./vendor/` before `pip install -r requirements.txt`).
- **Offline Venv Reinstall, Imports & Regressions:** Installed vendored wheel offline into `backend/.venv` (`--no-deps --force-reinstall --no-index`), verified `import main`, `0` `/api/v1/integration/*` routes mounted by default, `38/38` `connector/*.py` parity (`diffs=[]`), all 4 `HT_SHOPIFY_*` gates `false`, and `commerce_integration_*` DB counts unchanged (`operations=5`, `operation_recovery=5`, `api_trail=4`, remaining `23` tables=`0`). Full 12-module backend integration suite: **76 run (`71 PASS`, `5` DB-gated skips, `0` failed, `0` errors in `21.496s`)**; 18-module Windows-safe Shopify connector suite under CPython audit hook: **240 passed, 0 failed in `11.23s`** (`126` `fcntl` cases remain `BLOCKED` on Windows). Updated [SHOPIFY_BACKEND_API_HANDOVER.md](file:///C:/aws_Local_testing/Ecom-Integration/shopify/final_docs/audit/SHOPIFY_BACKEND_API_HANDOVER.md); stopped before commit/push.


## 60. Run V2 Figma Implementation & Final KliK Functional Closure (2026-12-18)

- **Scope:** Closed all 6 Trek & Social privacy/authorization/synchronization defects, implemented the 29-frame Figma Run V2 standalone journey (preserving official UCGE challenge eligibility separation & keeping official running rewards disabled), updated KliK Fitness integration (`KlikFitnessCombinedScreen` Run & Trek history + removed redundant overview `Source:` pill), and installed the dev-flavor iOS build (`FLAVOR=dev`, `http://192.168.1.16:8891`) in-place onto `Admin’s iPhone` (`43922FE0-1D3C-56AE-921E-F9B285256AD8`).
- **Backend Defects Closed (`8ec6a8b..HEAD` on `integrate/canonical-full-stack-closure`):**
  1. `services/activity_exclusion.py`: Shared canonical identity resolution & PostgreSQL advisory lock (`activity:{canonical_uid}`), plus symmetric Run/Trek mutual exclusion (`assert_no_run_conflict_for_trek`, `assert_no_trek_conflict_for_run`) enforced inside both `repositories/running.py` (`create_session`, `complete_session`, `abort_session`) and `repositories/trek.py` (`create_session`, `complete_session`, `abort_session`).
  2. `services/trek_service.py` & `routers/stories.py`: Enforced `_authorize_trek_session_viewer` for `PRIVATE` (`403`), `FRIENDS` (accepted unblocked buddy + `COMPLETED`/`ACCEPTED`), and `DISCOVER` (unblocked + `COMPLETED`/`ACCEPTED`), stripped sensitive/private fields (`personal_notes`, `submission_hash`, `validation_details`, `rejection_reason`, `PRIVATE` pins, non-owner pin notes/`accuracy_metres`, unapproved/blocked buddy tags), and gated `trek-pins/` media downloads via `can_view_pin_media` (`FileResponse` in local mode, `302` signed URL in S3 mode).
  3. `services/trek_service.py`: Fixed `respond_invitation` so `"CANCELLED"` routes idempotently through `cancel_ping_invitation`.
  4. `repositories/trek.py`: Enforced `user_blocks` and active/non-deleted profile checks inside `list_accepted_buddy_rows` and `is_accepted_buddy`.
  5. `services/buddy_ping_poke_service.py` & `routers/users.py`: Removed UUID probing in `search_users_for_buddy`, enforced `is_hidden_from_search` on `lookup_user_by_public_handle` and `GET /api/users/by-handle/{public_id}` (except owner or accepted buddy), and omitted `inviter.id` from unauthenticated `resolve_buddy_invite_token`.
- **Verification:** `64/64` PG17 backend pytest cases passed (`healthtribe_canonical_final_test`; `test_w1_currency_valuation.py` separately errors because of its intentional `db_name == 'healthtribe_test'` safety guard); `154/154` Flutter tests across 20 suites passed (`flutter analyze` 0 issues); Admin `tsc --noEmit` + Vitest (`15` files / `87` tests) passed; live FastAPI HTTP smoke verification passed on `:8891` (`1,304` OpenAPI routes).


## 61. Tribe Personalisation, YAP Mascot & Figma Widget Asset Closure (2026-12-18)

- **Migration & Seeding (`20261218_05_tribe_archetypes_seed_and_profile_personalisation.sql` + `_down.sql`):**
  - Idempotently seeded all 5 approved personal Tribe archetypes (`metabolic_rebuilder`, `super_movers`, `yoga_harmonizer`, `recomp_rebel`, `mystic_hybrids`) into `public.tribes`, `public.tribe_archetypes`, and `public.tribe_archetype_configs` (resolving previous 0-row / Join Tribe 404 root cause), and added `profiles.personal_tribe_*` columns. Verified 2x idempotent apply on `healthtribe_canonical_final_test` and full up/down rollback roundtrip on throwaway PG17 DB.
- **API & Repository (`repositories/tribe_personalisation.py`, `routers/tribes.py`, `routers/users.py`, `routers/challenges.py`, `routers/stories.py`, `routers/admin.py`, `schemas/stage3_config.py`, `services/stage3_config_service.py`):**
  - Separated personal wellness archetype from social community memberships, entitlements, and rewards: `GET /api/tribes/archetypes`, `GET /api/tribes/personal`, `POST /api/tribes/personal/confirm` (`409` on repeat Tribe switching), `GET /api/tribes/personal/members` (strictly filtering `is_hidden_from_search`, `is_deleted`, `is_deactivated`, `user_blocks`, exposing only safe public fields), `GET /api/tribes/personal/stories`, optional `tribe_key` filters on `/api/challenges-v2/official/available` & `/api/stories`, `GET/PUT /api/admin/tribes/archetypes*`, and Stage 3 `personalization` policy keys (`tribe_discovery_filters_enabled`, `tribe_floating_mascot_enabled`, `tribe_floating_mascot_peek_seconds`, `yap_mascot_variant`).
- **Verification:** `47/47` (`test_tribe_personalisation_and_seeding`, social/buddy/discovery, Stage 3) + `36/36` (`gulp`, `trek`, `running`, `klik`, `phase4`) passed on PG17 `healthtribe_canonical_final_test`; live FastAPI `:8891` exported `1,070` OpenAPI paths. Live Gemini Hinglish probe (`Besan ki roti, dahi, 1 katori daal aur gavar sabji`) returned upstream `504 DEADLINE_EXCEEDED` twice -> truthful `HTTP 503` (`simulated_inference: false`, `source_mode: live_gemini_error`, `retryable: true`).


## 62. Tribe Personalisation & YAP Final Hardening (`24c92cf..f7270e3`, 2026-12-18)

- **Social/Community Separation (`repositories/tribe_personalisation.py`, `routers/tribes.py`):** Removed `tribe_members` inserts and `tribes.member_count` bumps from `confirm_personal_tribe()`; hardened `POST /api/tribes/{tribe_id}/join` (`HTTP 409`) to prevent personal Tribe switching. Verified `175` PG17 profiles (`0` unassigned auto-promotions).
- **Privacy, Handles & Fail-Closed SQL Filtering (`repositories/challenges.py`, `routers/challenges.py`, `routers/stories.py`):** Enforced canonical `_ensure_public_handle`, `is_private` (owner/buddy only), `HTTP 403` arbitrary cohort rejection, bounded SQL `list_same_tribe_stories()`, pre-pagination SQL challenge filtering (using `a.target_unit`, `a.activity_code`, `a.activity_name`), and fail-closed `_get_tribe_runtime_mascot_config()`.
- **Verification:** `48/48` (`test_tribe_personalisation_and_seeding`, social/buddy, Stage 3) + `29/29` (`trek`, `running`, `klik`, `phase4`) passed on PG17; live OpenAPI refreshed (`1,070` paths); live Gemini Hinglish/English/Devanagari probes returned upstream `504 -> HTTP 503` (`PENDING_LIVE_PROVIDER_VERIFICATION`).


## 63. Final Application Consolidation, Meal Planning V2, Concurrency & Live AI Verification (2026-12-18)

- **Currency Concurrency Race Fix (`services/wallet_service.py`):** Refreshed `now_utc` inside `update_currency_config()` after acquiring `pg_advisory_xact_lock(hashtext('ucge_currency_config'))` (`lookup_time = max([now_utc, *eff_dates])`), resolving `CurrencyConfigurationError` under concurrent multi-threaded currency updates (`test_w1_currency_valuation.py` + `test_ucge_final_closure.py`). Preserved `1 Gold = 1,000 Silver = INR 1` and historical rows.
- **Exception Closures (`tests/test_moderation_1d_stage3.py`, `tests/test_w1_currency_valuation.py`):**
  - Updated `test_story_media_guard_resolves_legacy_evidence_before_s3_signature` to verify both `trek-pins/` (`can_view_pin_media` < `presigned_get_url`) and legacy story (`can_view_content` < `presigned_get_url`) branches explicitly plus behavioral unauth blocking before S3 presigning (`7/7` passed).
  - Updated `test_w1_currency_valuation.py` to skip DDL re-run when `currency_configurations` already exists on `conftest.py`-approved `healthtribe_canonical_final_test` and clean only test-created rows above `baseline_max_version` (`1` passed).
- **Live Gemini AI (`gemini-flash-latest`) & Live Activities Gate:**
  - Verified live `gemini-flash-latest` via FastAPI `TestClient` against PG17 (`source_mode: "live_gemini_flash_latest"`, `simulated_inference: false`): Hinglish (`"Besan ki roti, dahi, 1 katori daal aur gavar sabji"` -> `200`, `4/4` items), Hindi Devanagari (`200`, `4/4` items), English (`200` with automatic `503` retry recovery), multi-turn chat correction (`"2 besan ki rotis..."` -> `200`, `488 kcal`), and non-food PNG rejection (`200`, empty items).
  - Confirmed `live_activities_enabled: False` remains fail-closed across `routers/stage3_config.py:129` and `services/stage3_config_service.py` pending physical UAT release approval.
- **Full Verified Suite:** `61/61` passed in `17.17s` across 13 consolidated backend suites on `healthtribe_canonical_final_test`.



## 64. Phase 6B — Canonical Personalisation & Contextual Recommendation Engine (2026-12-18)

- **Isolated Worktree & DB:** Branch `feature/phase6-recommendation-intelligence` from `378ee5faf987f3c05472733107ea18e137638640` (`rc/final-application-consolidation-20261218`) in `~/health-tribe-phase6-backend`; isolated PG17 DB `healthtribe_phase6_backend_test`; verified live FastAPI on `:8896` (`1,087` OpenAPI paths).
- **Shared Contract (`phase6_contracts/SHARED_PHASE6_API_CONTRACT.json`):** Published authoritative contract & synthetic fixtures for Flutter (Agent A) and Web Admin (Agent C) covering `GET /api/recommendations/config`, `POST /api/recommendations/context`, `POST /api/recommendations/events`, and `/api/admin/stage3/recommendations/*`.
- **Saved Nutrition Hardening (`migrations/sql/20261218_06_phase6_recommendation_intelligence.sql`, `repositories/nutrition.py`, `routers/nutrition.py`, `services/stage3_config_service.py`, `routers/stage3_config.py`):**
  - Added optimistic `version` / `expected_version` (`409` conflict) and idempotent `submission_id` support to `nutrition_saved_meals` and `nutrition_grocery_lists`.
  - Added `PATCH /api/nutrition/grocery-lists/{plan_id}/checklist`, `POST /api/nutrition/grocery-lists/recalculate`, `DELETE /api/nutrition/grocery-lists/{plan_id}`, and `recalculate_grocery_list` meal-swap carry-over on `POST /api/nutrition/meal-plans`.
  - Added `commercial_recommendations_enabled`, `personalization_consent_granted`, `dismissed_categories`, and `DELETE /api/nutrition/personalization/preferences` reset/opt-out.
- **5-Layer Recommendation Engine & Stage 3 Governance (`schemas/recommendations.py`, `repositories/recommendations.py`, `services/recommendation_engine.py`, `routers/recommendations.py`, `routers/recommendations_admin.py`):**
  - Layer 1 batched context (`RECORDED` / `ESTIMATED` / `MISSING` / `STALE`), Layer 2 deterministic-first + bounded `gemini-flash-latest` category classifier, Layer 3 fail-closed eligibility & allergy/dietary safety (`_ELIGIBLE_LISTING_WHERE`), Layer 4 explainable ranking + disclosed sponsorship, Layer 5 EngagementCoordinator alignment & `support.tickets` complaint suppression (`OPEN_SUPPORT_COMPLAINT`).
  - Default `master_enabled: false` and all 8 placements disabled until published via Stage 3 Maker-Checker; preserved `/api/health/food-recommendations`, `1 Gold = 1,000 Silver = INR 1`, and official running rewards disabled.
- **Verification:** `4/4` (`test_phase6_recommendation_intelligence.py`) + `99 passed, 8 DB-gated/sibling-skipped, 0 failed` across 22 consolidated regression suites; benchmarked `POST /api/recommendations/context` (`p50=44.65ms`, `p95=64.72ms`, constant `15` DB queries).


## 65. Phase 6B Targeted Security, Attribution & Contract Closure (2026-12-18)

- **Cache & Kill-Switch Security (`services/recommendation_engine.py`, `repositories/recommendations.py`):**
  - Moved `idempotency_key` lookup to execute strictly AFTER live policy resolution, master/placement kill switches, consent withdrawal, Customer Care open complaints, quiet hours, caps, and catalog fetch.
  - Added `_revalidate_cached_decision()` and `invalidate_decision_idempotency()` so cached replays cannot bypass `KILL_SWITCH_ACTIVE`, `PLACEMENT_DISABLED`, `USER_CONSENT_WITHDRAWN`, `OPEN_SUPPORT_COMPLAINT`, `configuration_version` changes, expired `policy_expiry`, updated dietary/allergy exclusions, or product OOS/ineligible state.
- **Attribution Integrity (`migrations/sql/20261218_06_phase6_recommendation_intelligence.sql`, `repositories/recommendations.py`, `routers/recommendations.py`, `main.py`):**
  - Enforced server-side decision ownership (`DECISION_NOT_FOUND_OR_UNAUTHORIZED`), placement matching, `recommendation_items` membership (`RECOMMENDATION_NOT_IN_DECISION`), rejection of forged/conflicting client attribution (`ATTRIBUTION_CONFLICT`), and server-derived `category_id`, `product_id`, `sku_id`, `listing_id`, `brand_id`, and `campaign_id`.
  - Enforced `commerce_cart_items` line-item matching on `ADD_TO_CART_ATTRIBUTION` (never counted as confirmed conversions) and `commerce_order_items` line-item matching + `checkout.status='COMPLETED'` + `payment_status='PAYMENT_CAPTURED'` + `order.status IN ('PAID','PACKED','SHIPPED','DELIVERED')` + 7-day attribution window (`ATTRIBUTION_OUTSIDE_WINDOW`) + unique index `uq_recommendation_events_dedupe_order_conversion` on `CONFIRMED_CONVERSION_ATTRIBUTION`.
- **Commercial Privacy & Partner RBAC (`schemas/recommendations.py`, `schemas/stage3_config.py`, `services/stage3_config_service.py`, `routers/recommendations_admin.py`):**
  - Enforced synthetic-only `RecommendationSimulateRequest` (removed `user_id` with `extra="forbid"`, added `synthetic_consent_granted`); `/api/admin/stage3/recommendations/simulate` never resolves real production users or private health context.
  - Replaced metadata blocklist with strict `validate_strict_telemetry_metadata()` key allowlist (`ALLOWED_TELEMETRY_METADATA_KEYS` + `nested_context`, max depth 2, no arrays).
  - Locked `RecommendationSponsorshipCampaignSchema` to `audience_scope="GENERIC_BROWSING_INTEREST_ONLY"` and `health_targeting_blocked=True`, added pure `organic_score` (0% paid weighting influence), and invalidated active `recommendation_decisions` across all linked IDs on consent withdrawal/reset.
  - Added `is_partner_or_seller_actor()` denial (`HTTP 403 PARTNER_ANALYTICS_SCOPING_UNAVAILABLE`) on `/api/admin/stage3/recommendations/analytics` even when `?brand_id=` is supplied; verified singular `stage3.recommendation.*` permissions and mapped invalid policy draft validation cleanly to HTTP 422.
- **Contract Closure & Regression Verification:** Published authoritative contract `2.0.0` in `~/health-tribe-integrations/phase6_contracts/` with breaking-change alignment notice for Agents A and C; verified `20261218_06` `DOWN -> UP -> DOWN -> UP` on disposable PG17 DB; re-ran all 22 consolidated regression suites on `healthtribe_phase6_backend_test`: **`102 passed, 8 skipped, 0 failed`** in `29.85s` (`7/7` in `tests/test_phase6_recommendation_intelligence.py`), plus live server verified on `:8896` (`1,087` OpenAPI paths).


## 66. Final Implementation Closure — Club Execution Engine, Stage 3 Governance & Recommendation Taxonomy (2026-12-19)

- **Migrations:** Added `20261218_10_moderation_content_state_closure.sql` (+ `_down.sql`) and `20261218_11_club_execution_redemption_and_taxonomy.sql` (+ `_down.sql`, verified `UP -> DOWN -> UP` and applied on `healthtribe_phase6_final_integration_test`).
- **Club Execution, Governance & Asset Security:** Implemented `services/club_execution_service.py` (AST rule execution `ALL`/`ANY`/`AT_LEAST`, idempotent rewards, recurring limits, paid/invitation activation, cancellation preserving wallet, simulation, and atomic coin hold/confirm/release), upgraded `services/club_config_service.py` (Stage 3 Maker-Checker Submit/Approve/Publish/Kill-Switch, optimistic locking, full rollback working-row restoration, `defusedxml` SVG + PIL + magic-byte asset checks), registered `"club"` in `core/stage3_rbac.py`, extended `routers/club_config.py`, bridged `services/silver_club_rewards.py`, and reverted double-counting hold check in `services/commerce_coin_redemption.py`.
- **Recommendation Outcome & Tag Taxonomy:** Added `services/recommendation_taxonomy_service.py` and upgraded `services/recommendation_engine.py`, `repositories/recommendations.py`, `schemas/recommendations.py`, `schemas/stage3_config.py`, `services/stage3_config_service.py`, and `routers/recommendations_admin.py` (`sleep_recovery` from `user_vitals`, hydration & workout signals, multi-tag SKU/Product/Category scoring, `NEGATIVE` exclusions, no-backfill protection, `by_tag`/`by_outcome` analytics).
- **Regression Hardening & Verification:** Fixed `tests/conftest.py` non-loopback DB fail-closed guard, deterministic `current_utc_now()` clock pinning across `recommendation_engine.py` and tests, `test_gulp_hydration_closure.py`, `test_running_ucge_rewards.py`, `test_deployed_routes_v1_support_features.py`, and `test_commerce_integration_m4_repository.py`. Verified **`73 passed in 16.32s`** across 18 pytest suites and **1,127** OpenAPI paths / **1,372** operations on live `uvicorn` (`127.0.0.1:8893`).


## 67. Final Top-Up Closure — Paid Payment Lifecycle, Real Commerce Redemptions, Fail-Closed RBAC & Taxonomy Draft Isolation (2026-12-19)

- **Migration (`20261219_01_club_payments_commerce_governance_closure.sql` + `_down.sql`):** Verified `UP -> DOWN -> UP` on scratch DB `healthtribe_m20261219_scratch` and applied on `healthtribe_phase6_final_integration_test`. Added `club_membership_payment_intents`, `club_payment_webhook_events`, `club_feature_discovery_guides`, `club_user_guide_state`, `recommendation_taxonomy_snapshots`, `plan_options_json` / `downgrade_rules_json` on tiers, and `checkout_id` / `order_id` / `listing_id` / `expires_at` / partial-refund columns on `club_coin_reservations`.
- **P0 Payment & Commerce Lifecycle (`services/club_payment_service.py`, `services/club_execution_service.py`, `routers/club_config.py`, `repositories/commerce_orders.py`):**
  - Blocked unverified client `payment_reference` paid activation (`403 PAYMENT_VERIFICATION_REQUIRED`). Implemented server-generated Razorpay purchase intents (`POST /api/club/memberships/purchase-intent`), HMAC signature + amount/currency/tier/reuse verification (`POST /api/club/memberships/verify-payment`), renewal/upgrade extension, and idempotent Razorpay webhook handler (`POST /api/webhooks/razorpay/club`) with refund revocation.
  - Replaced client subtotal spoofing and customer `CONFIRM`/`REVERSE` (`HTTP 403`) with `POST /api/club/redemption/quote`, real catalog/stock-bound `POST /api/club/redemption/reserve` (advisory lock + configurable TTL expiry sweep `expire_stale_club_coin_reservations`), and atomic order confirmation/cancellation/partial-refund hooks inside `repositories/commerce_orders.py`.
- **P0 Governance, Guides & Recommendation Taxonomy (`routers/club_config.py`, `services/club_config_service.py`, `services/recommendation_taxonomy_service.py`, `services/recommendation_engine.py`, `repositories/recommendations.py`):**
  - Removed permissive `if not roles: return` fallback in `_enforce_club_admin_rbac` (fail-closed `403 STAGE3_ROLE_UNASSIGNED_OR_REVOKED`).
  - Added backend-driven Feature Discovery guide endpoints (`/api/club/guide/state`, `/api/admin/club/guides`).
  - Isolated Club offers & Recommendation taxonomy edits behind immutable `PUBLISHED` snapshots + Stage 3 Maker-Checker lifecycle (`/api/admin/stage3/recommendations/taxonomy/*`); removed `limit=1000` / `limit=120` runtime caps; enforced `SKU > PRODUCT > CATEGORY` override precedence.
- **Verification:** **74 passed, 0 failed** in `17.40s` across 18 canonical closure + P0 adversarial suites (`test_club_p0_payments_commerce_governance_adversarial.py`), **1,141** OpenAPI paths / **1,387** operations. Note: 20 Windows commerce offline tests assert `db_name == 'healthtribe'` by design and were not mutated; `test_buddy_ping_poke_e2e.py:317` has a pre-existing `CURRENT_DATE` UTC-vs-IST midnight rollover variance (`19:20Z` vs `00:50 IST`).


## 68. Final Sprints Acceptance Closure — Fail-Closed Payments, Mixed-Cart Checkout Coin Arithmetic, Commercial Default Removal & IST Reconciliation (2026-12-19)

- **Migration (`20261219_02_club_payment_status_and_commercial_cleanse.sql` + `_down.sql`):** Verified `UP -> DOWN -> UP` on scratch DB `healthtribe_m20261219_2_scratch` and applied on `healthtribe_phase6_final_integration_test`. Cleansed unapproved commercial defaults (`49900`/`129900`/`99900` paise) on `club_membership_tiers` & `club_ecosystem_snapshots` back to `0`/`[]` (also removed from `20261219_01`), and added `PENDING_CAPTURE` / `PARTIALLY_REFUNDED` / `PAYMENT_PENDING_CAPTURE` / `PAYMENT_PARTIAL_REFUND` check constraints.
- **Paid Membership Fail-Closed & Lifecycle (`services/club_payment_service.py`, `routers/club_config.py`, `services/club_execution_service.py`):**
  - Enforced fail-closed `fetch_razorpay_payment` (`502` on gateway outage, `422` on incomplete gateway payload, durable autonomous commit `_record_intent_failure_or_pending_autonomous` so HTTP errors preserve failure/pending DB state).
  - Kept `authorized` payments in `PENDING_CAPTURE` without granting access; added restart recovery `POST /api/club/memberships/payment-intents/{intent_id}/recover`; enforced out-of-order `payment.captured` webhook ignore guard for `REFUNDED`/`PARTIALLY_REFUNDED`/`CANCELLED` intents; added renewal rollback (`prior_expires_at` / `prior_payment_reference`) and proportional partial-refund day trimming; added `downgrade_rules_json.fallback_tier_code` execution inside `evaluate_user_club_ecosystem`.
- **Commerce Checkout Coin Pricing, Double-Hold Fix & Mixed-Cart Returns (`club_payment_service.py`, `commerce_checkout.py`, `commerce_orders.py`, `schemas/commerce_checkout.py`, `routers/commerce_checkout.py`):**
  - Disabled detached holds without `checkout_id` (`422`); wired `club_offer_code`, `club_coins_amount`, and `club_denomination` into atomic `POST /api/commerce/checkout`; fixed double-subtraction interaction where `reserve_coins_with_commerce` debited `denomination_wallets` immediately while also incrementing `commerce_checkouts.coins_held` (`wallet_service` checks `SUM(coins_held)`).
  - Enforced `PUBLISHED`-only offer snapshot isolation, authoritative offer-stacking verification, mixed-cart return fidelity (`create_order_return` item cash basis & `listing_id` partial refund excluding ineligible lines), `reconcile_club_reservation_for_order_in_cur(action="RELEASE")` on checkout release/expiry, and auto-refund fallback on unrecoverable late capture.
- **Recommendation Governance, Guide Eligibility & IST Date Fixes (`recommendation_engine.py`, `recommendation_taxonomy_service.py`, `buddy_ping_poke_service.py`, `official_challenge_activity.py`):**
  - Lifted `limit=120` catalog cap (`limit=None`), added `:tax-{tax_version}` attribution + `TAXONOMY_CONFIG_UNAVAILABLE` fail-closed gate, validated `linked_policy_id` on taxonomy publish, enforced guide `platform`/`app_build`/`eligible_tiers` evaluation, and fixed `Asia/Kolkata` timezone handling in `buddy_ping_poke_service.py` and `reconcile_nutrition_dates()`.
- **Verification (`healthtribe_phase6_final_integration_test`):** **`90 passed, 0 failed`** in `30.60s` across 21 closure suites (`test_club_execution_and_governance`, `test_club_p0_payments_commerce_governance_adversarial`, `test_buddy_ping_poke_e2e`, `test_klik_your_meal_challenge`, etc.); broader 22 non-Windows regression suites **`115 passed, 3 skipped, 1 failed`** (`test_discovery_phase3_security_concurrency.py::test_05_explain_analyze_synthetic_scale_and_deep_rules` timed `813.9ms` vs `500ms` budget); live OpenAPI **1,142** paths.


## 69. Targeted Release-Hardening Sprint — Durable Late-Capture Refunds, Strict Plan Approval & Entitlement Ledger Reconstruction (2026-12-19)

- **Additive Provenance Migration (`20261219_03_p0_refund_audit_entitlement_and_provenance.sql` + `_down.sql`):** Verified `pg_dump` backup, forward, down, re-forward idempotency, and provenance preservation (`ADMIN_CONFIGURED` vs `UNAPPROVED_SEED`) in `healthtribe_m20261219_3_scratch`; applied to `healthtribe_phase6_final_integration_test`. Preserved immutable historical `club_ecosystem_snapshots` and legitimately approved commercial plans.
- **Durable Late-Capture Refunds & Cumulative Coin Restoration (`repositories/commerce_orders.py`, `services/club_payment_service.py`):**
  - Replaced swallowed `create_razorpay_refund_paise` exceptions across verify, recovery, and webhook late-capture paths with durable `commerce_late_capture_refunds` persistence (`UNIQUE provider_payment_id` double-refund lock, `retry_count`, `last_error_type`/`message`, `retry_late_capture_refund`), restricted auto-refunds strictly via `_is_inventory_exhaustion_or_expiry_conflict()`, and handled late captures discovered on already-`EXPIRED` checkouts during `recover_checkout_payment()`.
  - Fixed cumulative floor-rounding drift on multiple partial returns in `reconcile_club_reservation_for_order_in_cur(action="PARTIAL_REFUND")` using cumulative listing/order refund tracking in `partial_reversals_json`.
- **Membership Strict Plan Approval & Multi-Purchase Ledger Reconstruction (`services/club_payment_service.py`, `services/club_config_service.py`):**
  - Enforced explicit `status == 'APPROVED' and is_published is True` (or `commercial_approved is True` with matching `billing_period`), advisory `(user_id, tier_code)` xact locking, autonomous `conflicting_payment_id` logging without self-deadlock, multi-capture rejection (`409`), cumulative partial-refund day trimming, and `_reconstruct_membership_entitlement_from_ledger_in_cur()` so refunding older intents preserves later active paid entitlements. Updated `club_config_service.py` to preserve `plan_options_json`, `downgrade_rules_json`, and `commercial_approved` provenance on upsert/rollback.
- **Recommendations Subcategory & Campaign Validity (`services/recommendation_engine.py`):** Expanded category outcome/tag matches across active child subcategories with strict `SKU > PRODUCT > SUBCATEGORY > PARENT CATEGORY` precedence and enforced sponsorship `effective_from`/`effective_until` dates.
- **Verification:** Expanded `tests/test_club_p0_payments_commerce_governance_adversarial.py` (+4 P0 adversarial tests); verified **`55 passed, 0 failed` in `13.53s`** across all 14 Club/Recommendation/Commerce/Discovery suites (`test_discovery_phase3_security_concurrency` included); OpenAPI **1,142** paths. (`test_commerce_integration_after_sales.py` requires `db_name == 'healthtribe'` by design.)



## 70. Release Acceptance, Migration Safety & Handover Reproducibility Closure (2026-12-19)

- **Migration Safety `20261219_01 → 02 → 03` + Legacy Recovery (`migrations/sql/`):**
  - Removed in-place `club_ecosystem_snapshots` updates from `20261219_01` and `20261219_02`; added fallback guide loading in `services/club_config_service.py::get_published_club_config` when historical published snapshots omit `'guides'`.
  - Restricted `20261219_02` commercial stripping strictly to `updated_by IS NULL AND NOT EXISTS (...approved snapshot for that tier_code...)` with `jsonb_typeof` guards so valid Admin-configured/approved prices (`49900`/`129900`/`99900`) are never erased.
  - Extended `20261219_03` (`+ _down.sql`) with `commercial_approved_snapshot_version`, `commercial_approved_event_id`, and `commercial_approval_details_json` correlated per `tier_code` via `LEFT JOIN LATERAL` against `club_ecosystem_snapshots` & `stage3_config_audit_log`.
  - Added idempotent recovery script `migrations/sql/recover_20261219_02_erased_commercial_plans.sql` restoring Maker-Checker/audit-backed plans without restoring unapproved seed rows.
  - Verified fresh `01→02→03` (colliding prices, immutable snapshot SHA-256, malformed JSON, idempotency, `pg_dump`/`pg_restore`), legacy `02→03→recover` (twice idempotent), and intact `user_coin_wallets`/`club_user_memberships` on scratch PG DBs.
- **Crash-Safe Late-Capture Recovery, Admin RBAC & Commercial Approval Sync:**
  - Added `integrations/payment.py::fetch_razorpay_refunds_for_payment()` and crash-after-gateway-refund reconciliation inside `repositories/commerce_orders.py::execute_and_record_late_capture_refund()` so stuck `PROCESSING`/`FAILED` rows reconcile to `REFUNDED` without double-refunding.
  - Added Admin late-capture visibility & RBAC-guarded retry routes (`GET /api/admin/commerce/checkouts/late-capture-refunds` [`stage3.club.view`], `POST .../retry` [`stage3.club.publish`]) in `routers/commerce_orders.py` / `services/commerce_orders.py`.
  - Stamped per-tier approval provenance during `approve_club_draft_snapshot()` & `upsert_club_tier()` (`services/club_config_service.py`) and synchronized strict `status == 'ACTIVE' && commercial_approved == True` predicate across `_resolve_plan_pricing` and Flutter `ClubTierRemoteConfig.purchasablePlans`.
- **Verification (`healthtribe_phase6_final_integration_test`):**
  - Expanded `tests/test_club_p0_payments_commerce_governance_adversarial.py` (+3 P0 tests: crash recovery + Admin RBAC retry, commercial approval provenance sync, and full 8-placement recommendation acceptance); **22/22 passed (`8.09s`)** across Club P0 & Recommendation suites.
  - Resolved 20 DB-name-dependent commerce integration tests (`test_commerce_integration_{after_sales,host_http,offline_acceptance,order_dispatch}.py`) against allowed local test DBs using vendored `vendor/healthtribe_shopify_connector-0.1.0-py3-none-any.whl` and rolled-back fixture normalization (`20/23 passed`, 3 Windows `earthed-soul` SKU `3c2ae773-...` fixture tests honestly failing without remote DB seed).
  - Discovery 500-row `EXPLAIN ANALYZE` scale benchmark (`test_discovery_phase3_security_concurrency.py::test_05`): **p50 = 32.51ms, max = 35.24ms** (Planning `0.176 ms`, Execution `34.795 ms`).
  - Full backend pytest sweep across all files: **890 passed, 21 pre-existing/env-dependent failed (`test_all_endpoints`, `test_notifications`, Cognito/AWS mock tests, 3 `earthed-soul` SKU tests, `LOCAL_JWT_SECRET`/`snapshots` legacy tests), 34 skipped**.

- **RC3 Closure (`20261219_04`, Refund Fencing, Provenance & Regression Closure):**
  - Added `migrations/sql/20261219_04_p0_rc3_refund_fencing_and_provenance_hardening.sql` (+ `_down.sql`) adding `PROVIDER_PENDING`, `attempt_token`/`lease_expires_at` worker fencing, immutable `commerce_late_capture_refund_events` (`fn_commerce_lcr_events_immutable`), `club_membership_tiers.commercial_plan_digest`, `club_ecosystem_snapshots.payload_sha256` immutable payload trigger, and `club_commercial_recovery_quarantine`.
  - Hardened `integrations/payment.py` (paginated `count=100` refund lookup, strict status/currency normalization, `X-Razorpay-Idempotency`), `repositories/commerce_orders.py` (5-tuple identity matching, lookup fail-closed, webhook convergence), `schemas/commerce_orders.py` / `services/commerce_orders.py` / `routers/commerce_orders.py` (typed `LateCaptureRefundListResponse` & `LateCaptureRefundRetryRequest` with `StrictBool` + `stage3.club.approve` override + redacted error/metadata), and `services/club_config_service.py` (Maker self-approval blocked + scalar JSON array guard).
  - Hardened `20261219_02`, `20261219_03`, and `recover_20261219_02_erased_commercial_plans.sql` (dry-run default, signed allowlist, quarantine table, 2-run byte-identical idempotency).
  - Verified full suite (`896 passed, 19 pre-existing/env failed, 34 skipped`), 4/4 `tests/test_rc3_p0_refund_and_provenance_hardening.py`, 13/13 `test_club_p0_payments_commerce_governance_adversarial.py`, Discovery 500-row `EXPLAIN ANALYZE` (`0.261 ms`), and OpenAPI (`1,144 paths / 1,390 ops / 626 schemas`).

- **RC4 Assurance Closure (`20261219_05`, Recovery/Immutability, Allergy Safety Fix, 8-Placement Outcome Tests & Offline Shopify Fixture):**
  - Added `migrations/sql/20261219_05_rc4_recovery_and_provenance_immutability.sql` (+ `_down.sql`), `migrations/sql/rollback_20261219_02_commercial_recovery.sql`, and hardened `migrations/sql/recover_20261219_02_erased_commercial_plans.sql` (dry-run zero writes, non-empty allowlist, manifest digest + full backup comparison, advisory locks, snapshot SHA/status/DELETE immutability, PG role privilege `REVOKE`s).
  - Fixed `_passes_eligibility_and_safety()` in `services/recommendation_engine.py` so allergen/ingredient checks apply to all products rather than only hardcoded `_CONSUMABLE_CATEGORY_PREFIXES` category slugs.
  - Added `tests/test_rc4_assurance_closure.py` (`test_rc4_01`, `test_rc4_02` non-vacuous across all 8 placements + inheritance/SKU precedence/allergy/expiry/rollback/kill-switch, `test_rc4_05` Razorpay HTTP contract), strengthened `test_p1_rc3_07` non-vacuously, replaced external SKU dependency in `test_commerce_integration_offline_acceptance.py` (`test_07`, `test_08`, `test_10`; gated `test_11`), and added `SET LOCAL ht.allow_test_cleanup = 'true'` to Club snapshot teardowns.
  - Full pytest suite: **904 passed, 14 classified failures (`0` teardown errors), 35 skipped**; targeted RC4+RC3+ClubP0+Commerce+Rec suite: **39 passed, 1 skipped**.

- **RC4.1 Final Safety Patch & Canonical Freeze (`20261219_07`, `rc/rc4.1-freeze-20261219`):**
  - Added additive `migrations/sql/20261219_07_rc4_1_recovery_and_snapshot_hardening.sql` (+ `_down.sql`) after reserved OMS slot `06`: locks applied manifest `after_state_json`/`applied_count`/`applied_at`/`exact_provenance_exception`/`exception_reason`, extends `fn_club_snapshots_immutable_payload()` to `ROLLED_BACK`, blocks `IN_REVIEW` regressions, and keeps `ROLLED_BACK`/`SUPERSEDED` terminal.
  - Hardened `recover_20261219_02_erased_commercial_plans.sql` and `rollback_20261219_02_commercial_recovery.sql`: backup verification cannot be disabled via `ht.recovery_require_backup='false'` without symmetrical manifest+session `exact_provenance_exception` and matching reason; sorted tier-level advisory locks + `SELECT ... FOR UPDATE OF t` + atomic CAS prevent overlapping cross-run races; rollback compares all live provenance columns + audit log against `after_state_json` and fails closed on post-recovery edits, restoring complete `before_state_json` (`commercial_approved_by/at`, `updated_by/at`, `commercial_approval_details_json`).
  - Restricted recommendation taxonomy test cleanups in `test_rc4_assurance_closure.py`, `test_rc3_p0_refund_and_provenance_hardening.py`, `test_recommendation_taxonomy_and_outcomes.py`, and `test_club_p0_payments_commerce_governance_adversarial.py` strictly to test-owned `created_by`/version rows without deleting unrelated taxonomy versions; added adversarial PG17 tests `test_rc4_1_01` and `test_rc4_1_02`; targeted 9-file PG17 suite passed (`48 passed, 1 gated external-store skip in 13.09s`) and PG17 migration round-trip `05 -> OMS 06 -> 07 UP -> DOWN -> UP` passed cleanly.

## 71. RC4.3 Final Consolidation, Social Audit Revalidation, OMS H2A & Connected Commerce Closure (2026-12-19)

- **Worktree & Branch:** `/Users/nirmalapanchole/health-tribe-rc4-3-consolidation/backend` on `integrate/rc4.3-final-consolidation` (preserving frozen tags `rc/rc4.1-freeze-20261219` and `rc/rc4.2-release-consolidation-20261219`; local only — zero remote pushes).
- **Additive Migrations (`20261219_11` & `20261219_12`):**
  - Added `migrations/sql/20261219_11_oms_h2a_schema_reconciliation.sql` (+ `_down.sql`, order `98` in `migrations/CANONICAL_POST_MANIFEST_ORDER.json`) reconciling OMS H1/H2A warehouse, inventory, fulfillment, and settlement schema contracts with `20261219_08`.
  - Added `migrations/sql/20261219_12_snapshots_column_reconciliation.sql` (+ `_down.sql`, order `99`) idempotently reconciling `public.snapshots` (`image_url`, `target`, `target_id`) across legacy local/fresh baselines and `routers/snapshots.py`, `repositories/snapshots.py`, and `repositories/moderation.py`. Verified `UP -> idempotent UP -> DOWN -> UP` on both `healthtribe_rc4_3_consolidation_test` and `healthtribe_rc4_3_fresh_mig_test`.
- **Agent A & Connected Commerce C01–C16 Closures:**
  - Closed remaining backend social/moderation/story/commerce hardening items in `main.py`, `routers/stories.py`, and `services/club_payment_service.py`; added `tests/test_rc4_3_agent_a_gap_closure.py` (`2/2` passed) and re-verified independent `adversarial_social_audit_part1.py` & `adversarial_social_audit_part2.py` against disposable PG17.
  - Added `tests/test_rc4_3_commerce_c01_c16_e2e.py` (`2/2` passed: `test_c01_to_c15_connected_commerce_e2e` and `test_c16_negative_commerce_controls`) covering Maker-Checker recommendation & Club Gold offer publish, all 8 canonical placements, impression/click -> cart -> checkout attribution, Razorpay payment verification & order creation, `20261219_11` OMS schema + `PACKED/SHIPPED/DELIVERED` progression, `/api/v1/support/customer/*` Bearer JWT ticket linkage, partial return proportional refund & coin restoration, and negative controls.
  - Fixed stale `INSERT INTO public.tribes (..., created_by)` test fixture in `tests/test_phase5_catalog_media.py` matching `tribes_migration.sql`.
- **Full Backend Sweep & Failure Reconciliation:**
  - `APP_ENV=local` (`tests/ auth_isolated/tests/ --ignore=tests/integration` and 3 `APP_ENV=test` Cognito/OTP files): **894 passed, 35 skipped, 18 subtests passed** (`0` failures).
  - `APP_ENV=test` (`test_auth_identity_behavioral_regression.py`, `test_aws_otp_mobile_behavior.py`, `test_chia_login_integration.py`): **19 passed, 3 subtests passed** (`0` failures).
  - `tests/integration/` (excluding standalone live-HTTP CLI scripts `test_all_endpoints.py` & `test_notifications.py`): **5 passed**.
  - Targeted PG17 adversarial + RC4.3 closure 5-file suite (`test_rc4_3_agent_a_gap_closure.py`, `test_rc4_3_commerce_c01_c16_e2e.py`, `test_rc4_2_social_adversarial_regression.py`, `test_rc4_assurance_closure.py`, `test_club_p0_payments_commerce_governance_adversarial.py`): **25 passed in 9.29s**.
  - OpenAPI & PG17 schema exported (`1,147` paths / `1,393` ops; `326` public + `52` support + `1` auth tables).


## 72. RC4.4 Final Consolidation, Commerce H2B/H3/H4, Android OTP, Legal Hub, Data Firewall & Native Billing Foundation (2026-12-19)

- **Worktree & Branch:** `/Users/nirmalapanchole/health-tribe-rc4-4-consolidation/backend` on `integrate/rc4.4-final-consolidation` (preserving frozen tags `rc/rc4.1-freeze-20261219`, `rc/rc4.2-release-consolidation-20261219`, `rc/rc4.3-release-consolidation-20261219`; local only — zero remote pushes).
- **OMS H2B Integration & Additive Migrations (`20261219_13` & `20261219_14`):**
  - Integrated H2B (`6abd8de7`) three-way reconciled onto RC4.3; re-slotted colliding H2B migration to `migrations/sql/20261219_13_unified_oms_h2a3_closures.sql` (+ `_down.sql`, order `100` in `CANONICAL_POST_MANIFEST_ORDER.json`).
  - Added `migrations/sql/20261219_14_rc4_4_policy_billing_and_otp_hardening.sql` (+ `_down.sql`, order `101`) introducing `otp_auth_login_sends.failed_attempts` + `'superseded'`/`'locked'` states, 7 Legal Hub tables (`legal_documents`, `legal_document_versions`, `user_legal_acceptances`, `user_purpose_consents`, `legal_grievance_requests`, `transaction_policy_snapshots`, `legal_policy_audit_log`), and Native Billing ledger/tier metadata (`club_payment_transactions`, `club_native_webhook_events`, `club_membership_tiers` native billing columns). Verified `UP -> idempotent RE-UP -> DOWN -> RE-UP` on `healthtribe_rc4_4_fresh_mig_test`.
- **Android OTP P0 Hardening (`services/otp_proof_ledger.py`, `services/otp_login_service.py`):**
  - Safe retry up to 5 wrong OTP attempts via `release_failed_verify()` (`'locked'` on 5th wrong attempt), fail-closed 503 on uncertain 5xx (`mark_uncertain`), and safe 15-second resend supersede (`429` before cooldown). Verified `12 passed` across `test_rc4_4_otp_android_closure.py`, `test_p0_otp_session_gate.py`, and `test_otp_transaction_safety.py`.
- **Canonical Legal Hub, Recommendation Data Firewall, Native Billing Foundation & AASA Parity:**
  - Added `repositories/legal_policies.py`, `services/legal_policies_service.py`, and `routers/legal_policies.py` (8 active public documents, user acceptances, purpose consents, grievance tickets, Maker-Checker draft/submit/approve/publish/rollback/audit, and `capture_transaction_policy_snapshot_in_cur`).
  - Enforced Recommendation Platform Policy Data Firewall across `repositories/recommendations.py` (blocking `user_vitals`, `hlth_issues`, `doc_limits`, and HealthKit/Health Connect `gulp_water_logs`), `schemas/stage3_config.py`, `services/stage3_config_service.py`, and `services/recommendation_engine.py` (`sleep_state = "BLOCKED_BY_FIREWALL"`). Fixed `get_unmapped_catalog_report()` (`services/recommendation_taxonomy_service.py`) ordering (`updated_at DESC NULLS LAST`) so newly created catalog items surface reliably.
  - Added `services/native_billing_service.py` + `routers/club_config.py` native StoreKit/Play billing routes gated strictly behind default OFF flags (`HT_APPLE_BILLING_ENABLED=0`, `HT_GOOGLE_BILLING_ENABLED=0`, `HT_NATIVE_BILLING_PRODUCTION_ENABLED=0`); expanded AASA route matrix in `services/buddy_ping_poke_service.py`.
- **Verification (Post-Final Edit):**
  - **22 Targeted Acceptance & Closure Suites:** **`108 passed in 25.17s`** (`0 failed`).
  - **Cognito `APP_ENV=test` Identity & CHIA Suites:** **`9 passed in 0.55s`** (`test_auth_identity_behavioral_regression.py`, `test_chia_login_integration.py`); **`12 passed in 5.95s`** (`test_phase3_media_modules.py`, `test_profile_avatar_media.py` with `PUBLIC_API_BASE_URL=http://127.0.0.1:8000`).
  - **Full `pytest -q tests` Sweep (`APP_ENV=local`):** **`938 passed, 30 env/pre-existing failed, 35 skipped, 21 subtests passed in 138.23s`** (all 30 failures reconciled: 17 pre-cloned DB `uq_ci_connections_one_active_per_seller_role` fixture conflicts, 9 `APP_ENV=test`/pre-custom-auth OTP tests, 2 live-HTTP integration CLI scripts, 2 `PUBLIC_API_BASE_URL` port mismatch tests).
  - **OpenAPI & PG17 Schema Export:** **`1,168` paths / `1,415` ops / `644` schemas** (`artifacts/openapi_rc4_4.json`); PG17 **`337` public / `52` support / `1` auth tables**.


## 73. RC4.4.1 Corrective Candidate, 30-Failure Reconciliation & Store Compliance Hardening (2026-12-19)

- **Worktree & Branch:** `/Users/nirmalapanchole/health-tribe-rc4-4-consolidation/backend` on `integrate/rc4.4.1-corrective-candidate` (branched cleanly from frozen tag `rc/rc4.4-release-consolidation-20261219` `5588c7eb4780ef914ccb09ed7708b93ba4d00732`; zero SQL schema changes, zero `_down.sql` runs on populated DBs, native billing & live OMS writeback flags remain `OFF`).
- **Store Compliance Purpose Consent Addition (`repositories/legal_policies.py`):**
  - Added `"ai_nutrition_processing"` (`False` opt-in default) to `ALLOWED_PURPOSES` and `DEFAULT_PURPOSE_STATES` for explicit third-party AI (Google Gemini) user opt-in/revocation alongside existing grievance intake (`/api/legal/grievances`).
- **Backend 30-Failure Reconciliation & Commerce Fixture Isolation (`tests/test_commerce_integration_{order_dispatch,after_sales,offline_acceptance}.py`):**
  - Reconciled all 30 failures reported in baseline `/tmp/rc44_pytest_final.log`:
    - **17 Commerce Integration tests:** Fixed shared-DB pre-seeded seller fixture collisions (`uq_ci_connections_one_active_per_seller_role`) by inserting isolated in-transaction synthetic `THIRD_PARTY` sellers inside `setUp` (rolled back in `tearDown`), with vendored `vendor/healthtribe_shopify_connector-0.1.0-py3-none-any.whl` on `PYTHONPATH` -> **`20 passed, 1 external-store skipped in 2.62s`**.
    - **9 Auth/OTP/CHIA tests:** Verified **`19 passed, 3 subtests passed in 0.31s`** under `APP_ENV=test AUTH_MODE=cognito LOCAL_DEV_MODE=false`.
    - **2 Media/Avatar tests + H2B + RC4.3 C01–C16:** Verified **`16 passed in 8.73s`** (`PUBLIC_API_BASE_URL=http://127.0.0.1:8000 LOCAL_STORAGE_ENABLED=true`).
    - **2 Manual Live-HTTP CLI scripts (`test_all_endpoints.py`, `test_notifications.py`):** Revalidated local FastAPI routes via `TestClient` (`POST /api/notifications/` non-admin `403`, `GET` `200`, `PATCH /read` `200 read=True`, `DELETE` `200`, `POST /api/bug-reports/` `201`) plus `TrailMiddleware`/`MerchantOAuth` host attributes (`HOST_REVALIDATION_PASS`).
- **Cross-Stack Verification (Post-Final Backend Edit):**
  - **Full Reconciled `pytest -q tests` (`APP_ENV=local`, excl. `APP_ENV=test` Cognito & 2 manual HTTP scripts):** **`921 passed, 35 skipped, 18 subtests passed in 110.56s`** (`0` failures).
  - **Store Compliance / Legal / Firewall / Billing / DeepLinks Targeted Suite (`4` files):** **`27 passed in 7.57s`**.
  - **RC4.3 Compatibility on Migrated RC4.4 PG17 DB (`20261219_14`):** Detached `rc/rc4.3-release-consolidation-20261219` (`7cd1cae`) backend mounted cleanly (`12/12` core endpoints `200 OK`, `RC4_3_COMPATIBILITY_ON_RC4_4_DB: PASS`).
  - **OpenAPI & PG17 Schema:** **`1,168` paths / `1,415` ops / `644` schemas** (`openapi_rc4_4_1.json`); PG17 **`337` public / `52` support / `1` auth tables**.


### RC4.4.2 Consolidation — P0 Server AI Consent, Google Play Review Gate & Store Compliance Closure (2026-12-19)
- **Branch:** `integrate/rc4.4.2-release-closure` (from frozen `rc/rc4.4.1-release-consolidation-20261219` `ee1997c9094c60189a977152d698ba46bae526a9`).
- **P0 Server-Side AI Consent Enforcement:**
  - Migration `20261219_15_rc4_4_2_ai_consent_and_store_review.sql` (order `102`, verified `UP -> idempotent UP -> DOWN -> RE-UP`) adds `'ai_health_lab_processing'` alongside `'ai_nutrition_processing'` on `user_purpose_consents` and creates `google_review_login_attempts`, `google_review_cognito_grants`, and `consume_google_review_grant(...)`.
  - Added `services/ai_consent_guard.py` (`require_verified_ai_consent`, `has_verified_ai_consent_safe`) resolving canonical + linked alias user IDs (`canonical_identity`), enforcing fail-closed HTTP `403 AI_CONSENT_REQUIRED` / `503 AI_CONSENT_VERIFICATION_UNAVAILABLE` across `routers/nutrition.py` (`/food-search` skips Gemini safely, `/inference/{id}/rerun`, `/scan-food`, `/parse-voice`, `/chat`, `/chat/image`), `routers/health.py` (`/disease-profile/generate`, `/reanalyze`, `/parse-lab-report`, `reparse_user_documents`, `/chat`, `/analyze-image` + `routers/experts.py` & `routers/admin.py` reparse), `routers/pattern_break.py` (`/ai/chat`), `routers/wellness.py` (`ai_consent_granted` + optional authenticated check), and `services/recommendation_engine.py` (`_run_ai_category_classifier` fails closed to rule/keyword matching).
  - Updated `main.py` HTTP exception handler so dict exceptions preserve `AI_CONSENT_REQUIRED` / `AI_CONSENT_VERIFICATION_UNAVAILABLE`, `purpose_key`, and `surface`.
- **Google Play Restricted Reviewer Access:**
  - Added `services/google_review_login.py`, `services/google_review_session.py`, and `lambdas/cognito_otp/google_review_verify.py` (wired into `otp_login_service.py`, `verify_auth_challenge_response.py`, and both Cognito OTP Lambda deploy scripts), fail-closed unless `GOOGLE_REVIEW_LOGIN_ENABLED=true` & `OTP_AUTH_MODE=custom_auth` with zero hardcoded prod credentials.
- **Reconciled Legal Keys & Timestamp Hygiene:**
  - Verified exact 8 canonical keys (`terms`, `privacy`, `eula`, `community_guidelines`, `customer_policies`, `club_membership_rewards`, `consent_permissions`, `grievance_redressal`) without duplicates and preserved snapshots (`33`). Flagged missing `HealthTribe_Consolidated_Legal_and_Customer_Policies_v1.1.docx` (`BLOCKED_MISSING_SOURCE_DOCX`) and placeholder text in `terms`, `privacy`, `grievance_redressal` (`OWNER_APPROVAL_REQUIRED`).
  - Fixed wall-clock stale CSV timestamp in `tests/test_h2a2_red_green.py::test_h2a2_manual_workflows_all_ten_and_savepoint_quarantine`.
- **Post-Final Verification Counts:**
  - Store Compliance / AI Consent / Store Review / Legal (`6` files): **`29 passed in 18.40s`**.
  - Auth/OTP Cognito (`APP_ENV=test`): **`19 passed, 3 subtests passed in 0.67s`**.
  - Commerce Integration (`3` files): **`20 passed, 1 skipped in 3.71s`**.
  - H2B / C01-C16 / Media (`4` files): **`16 passed in 19.30s`**.
  - Full Reconciled Backend Suite (`APP_ENV=local`, excl. separate-env Auth/Commerce/H2B-Media & 2 CLI localhost scripts): **`893 passed, 34 skipped, 18 subtests passed in 83.36s`** (`0` failures).
  - OpenAPI (`openapi_rc4_4_2.json`): **`1,168` paths / `1,415` ops / `644` schemas**; PG17 tables: **`339` public / `52` support / `1` auth**.
