# CHALLENGE & REWARD SOURCE VALIDATION REPORT (PART F)

**Files Verified:**
- `canonical_repositories/app/lib/features/challenges/presentation/screens/challenge_hub_page.dart` (`_resolveStepsFromHealth`)
- `canonical_repositories/app/lib/core/services/nutrition_service.dart` (`saveMealBatch`)
- `Health-Tribe-App-device-qa/qa_server/discover_health_qa.py`
- `canonical_repositories/app/test/official_challenge_hub_flow_test.dart`
- `canonical_repositories/app/test/founder_uat_closure_test.dart`

---

## 1. Security & Data-Integrity Findings Resolved

| Finding | Resolution Implemented | Verification |
|---|---|---|
| **Manual step injection into official verified challenges** | `_resolveStepsFromHealth` in `ChallengeHubPage` returns nullable `int?`, explicitly excludes `'manual'` and `'fitness_manual'` source vitals, and skips challenge step sync when verified health data is absent instead of falling back to `0` or manual entry. | `founder_uat_closure_test.dart` & `official_challenge_hub_flow_test.dart` (within `91/91` pass) |
| **Direct QA check-in bypass on `step`/`run`/`walk` official challenges** | `POST /api/challenges-v2/official/{id}/check-in` in `discover_health_qa.py` rejects `step`, `run`, and `walk` challenge types with **HTTP `400`** (`must come from verified health sync / GPS runs`). | Verified in `test_founder_uat_closure.py` |
| **Duplicate unawaited challenge refresh on meal logging** | Removed duplicate unawaited `OfficialChallengesService.instance.refreshActiveProgresses()` invocation from `NutritionService.saveMealBatch`. | `founder_uat_closure_test.dart` |
| **Official running rewards policy** | Kept official running rewards disabled across all QA & development defaults; `1 Gold = 1,000 Silver = INR 1` preserved. | Audited across QA & Flutter flags |

---

## 2. Canonical Backend Parity Required (`PENDING_CANONICAL_BACKEND`)

In the canonical `htt-flutter` codebase, update `activity_adapters.py` (`USER_VITAL` `source_filter`) to enforce exclusion of `'manual'` and `'fitness_manual'` records at query/qualification time so server-side challenge engines never accept manually typed vitals for step, run, or walk verification.
