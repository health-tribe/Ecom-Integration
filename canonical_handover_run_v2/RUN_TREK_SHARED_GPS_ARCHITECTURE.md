# Run & Trek Shared GPS Mutual-Exclusion & Sync Architecture

## Backend Symmetric Exclusion (`services/activity_exclusion.py`)
1. **Canonical Identity & Locking:** `resolve_canonical_activity_scope(user_id)` resolves any linked user alias UUIDs to a single canonical user ID and all alias strings (`linked_ids`), then acquires a transaction-scoped PostgreSQL advisory lock (`pg_advisory_xact_lock(hashtext('activity:' || canonical_uid))`).
2. **Bidirectional Conflict Enforcement:**
   - **Run → Trek (`assert_no_run_conflict_for_trek`):** Blocks creating or completing a Trek session (`HTTP 409`) whenever an `ACTIVE` Run session or overlapping `COMPLETED`/`VALIDATED`/`PENDING` Run interval exists for the canonical identity.
   - **Trek → Run (`assert_no_trek_conflict_for_run`):** Blocks creating or completing a Run session (`HTTP 409`) whenever an `ACTIVE`/`PAUSED` Trek session or overlapping completed Trek interval exists.
3. **Wired Across Both Repositories:**
   - `repositories/running.py`: `create_session`, `complete_session`, and `abort_session` acquire the same advisory lock; `create_session` and `complete_session` invoke `assert_no_trek_conflict_for_run`.
   - `repositories/trek.py`: `_lock_user_activity_scope` delegates to `acquire_activity_scope_lock`, `_check_active_or_overlapping_run` delegates to `assert_no_run_conflict_for_trek`, and `transition_trek_session_state` enforces symmetric exclusion on paused/resumed/completed paths.

## Live & Automated Verification
- **Backend Automated (`test_trek_full_stack.py::test_trek_audience_privacy_media_cancel_and_symmetric_exclusion`):** Verified concurrent/overlapping Run ↔ Trek conflicts in both directions, paused Trek blocking Run start, and back-to-back sequential starts after completion/abort.
- **Live FastAPI (`127.0.0.1:8891`):** Verified live HTTP `409` both from active Run → `POST /api/v1/trek/sessions/start` and active Trek → `POST /api/v1/activity/running/start`.
- **Flutter Local Mutual Exclusion (`trek_feature_test.dart`):** `blocks concurrent Run via RunChallengeStore mutual exclusion` passed (`+4`).
