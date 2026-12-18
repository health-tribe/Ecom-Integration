# REWARD SETTLEMENT VERIFICATION REPORT

**Service:** `canonical_repositories/backend/services/gulp_hydration_service.py`  
**Router:** `canonical_repositories/backend/routers/hydration.py`  
**Currency Invariant:** `1 Gold = 1,000 Silver = INR 1` (canonical integer Silver ledger accounting via existing `WalletService`)

---

## 1. Settlement Architecture & Guards

- **Lifecycle States:** `NOT_CONFIGURED` -> `ACTIVE` -> `PENDING_VERIFICATION` -> `EARNED`, plus terminal/non-earning guard states `INTERRUPTED`, `INELIGIBLE`, `EXPIRED`, `CAMPAIGN_DISABLED`.
- **Policy Pinning:** Users qualifying under an active `PUBLISHED` campaign pin `campaign_id` and `policy_version` on `gulp_task_qualifications`. Subsequent policy drafts or edits do not alter historical settlements.
- **Kill Switches Preserved:** `rewards_payout_enabled = false` in seeded `v1` (`gulp_reward_campaigns`) prevents live wallet credits until governance approval; ordinary water tracking and qualification timer tracking continue unaffected.
- **Consumption Volume Neutrality:** Reward amounts never scale with litres consumed. Daily goal rewards only habit configuration, and clinician-directed fluid restrictions remain authoritative.

## 2. Retry Settlement Preconditions (`POST /api/hydration/rewards/{task_code}/retry-settlement`)

Before any wallet credit is attempted inside an atomic transaction (`SELECT ... FOR UPDATE` on profile, qualification, settlement, and campaign rows):

1. Authenticated `user_id` owns the hydration profile, qualification, and settlement row.
2. Live published campaign exists (`status = 'PUBLISHED'`), is within `[valid_from, valid_until]`, has `feature_enabled = true` and `rewards_payout_enabled = true`, and target task is enabled in the pinned policy.
3. A genuine prior settlement row exists in `FAILED` or `RETRY_PENDING` state with settlement mode `LIVE_LEDGER` (`SIMULATED_ONLY` rows cannot be promoted via retry).
4. No existing `CREDITED` transaction exists for `(user_id, task_code)` (idempotency key enforced).
5. Server-side `qualification_due_at <= NOW()` (client clocks ignored).
6. User meets platform (`ios`/`android`/`web`) and membership tier (`silver_club`/`basic`) rules of the pinned policy.
7. Live configuration and evidence revalidation pass (`for_settlement=True`: goal valid, reminders active, OS alert permission granted, native widget evidence present & within 6h settlement TTL).
8. `award_count < 1` (single lifetime award per task) and total campaign liability + task Silver remains within `campaign_cap_silver`.

## 3. Verified Negative Security Scenarios

Executed against local PostgreSQL 17 (`healthtribe_canonical_final_test`) in `tests/test_gulp_hydration_closure.py` and verified against live FastAPI `0.0.0.0:8891`:

| Scenario | Expected Result | Verified Outcome | Status |
|---|---|---|---|
| `retry-settlement` on `NOT_CONFIGURED` / no settlement | Reject (`409` / `404`), 0 wallet credits | Rejected `409` (`pytest` + live `192.168.1.16:8891`) | IMPLEMENTED_AND_VERIFIED |
| Premature settlement before `qualification_due_at` | Reject (`409`), qualification stays `ACTIVE` | Rejected `409`, 0 Silver credited (`pytest`) | IMPLEMENTED_AND_VERIFIED |
| `DRAFT` / unpublished campaign fallback | Disable rewards (`CAMPAIGN_DISABLED`), tracking works | `status = CAMPAIGN_DISABLED`, water logging 200 OK (`pytest`) | IMPLEMENTED_AND_VERIFIED |
| Unauthorized QA simulation (`GULP_ENABLE_QA_SIMULATION` unset) | Reject HTTP `403`, 0 simulated writes | Live `POST /api/hydration/rewards/evaluate {"simulate": true}` -> `403` | IMPLEMENTED_AND_VERIFIED |
| Authorized `SIMULATED_ONLY` evaluation isolation | Isolated `sim:gulp:` key, `award_count = 0`, `earned_silver = 0` | Verified `SIMULATED_ONLY` does not credit wallet or block real eligibility | IMPLEMENTED_AND_VERIFIED |
| Web platform bypass attempt on mobile-only policy | `INELIGIBLE` on `web` platform | Verified web bypass removed; rejected cleanly | IMPLEMENTED_AND_VERIFIED |
| Non-Silver-Club user on `silver_club` policy | `INELIGIBLE` until `silver_club_memberships` active row | Verified tier enforcement against `silver_club_memberships` | IMPLEMENTED_AND_VERIFIED |
| Stale (>6h settlement / >24h active) or generic `"gulp"` widget evidence | Transition to `INTERRUPTED` (`widget_removed`) / `NOT_CONFIGURED` | Generic `"gulp"` rejected (`NOT_CONFIGURED` live + `pytest`); stale widget `INTERRUPTED` | IMPLEMENTED_AND_VERIFIED |
| Concurrent duplicate settlement requests | Only 1 credit issued; idempotent key blocks double spend | Verified under DB row locks & idempotent key | IMPLEMENTED_AND_VERIFIED |
| Clinician fluid limit override via client `PUT /api/hydration/goal` | Reject `403`/`422` when disabling or raising limit | Admin limit clamps goal; client raise/disable blocked | IMPLEMENTED_AND_VERIFIED |
