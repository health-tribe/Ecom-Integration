# API Contract Verification (`API_CONTRACT_VERIFICATION.md`)

## Live Local Backend Reachability Check
- **Configured URL:** `http://192.168.1.15:8000` (local Mac `api_endpoints.dart` preserved)
- **Reachability Re-Check:** `curl -sS --connect-timeout 2 --max-time 3 http://192.168.1.15:8000/openapi.json` -> **`BACKEND_REACHABLE=false`** (connection refused).
- **Status:** All 8 required endpoints + auth + streak-protection routes are **`STATIC_SOURCE_VERIFIED` & `MOCK_VERIFIED`**; authenticated live runtime execution remains **PENDING** release gate, with `liveBackendVerified: false` and `_masterEnabled: false`.

## INT-01 / INT-02 / INT-03 Hardening Summary
1. **`GET /api/challenges-v2/official/{challenge_id}/rewards` (`INT-01`):**
   - Verified in canonical `repositories/challenges.py:2602-2672` that `upcoming_rewards` holds *unearned* configured rules and `earned_claims` holds *already credited* rewards.
   - Corrected `HostContractNormalizer.parseChallengeRewardsClaimable` to return `claimable: false` when only `upcoming_rewards`/`earned_claims` exist, return `claimable: null` if authoritative ID is missing, reject challenge/entity ID mismatches, and separate `challengeId`, `rewardRuleId`, `rewardClaimId`, and `eligibilityId`.
2. **Route-Specific Commerce Revalidation (`INT-02`):**
   - `RouteTarget.cart` calls `/api/commerce/cart` + `/api/commerce/checkouts/active` and never passes a cart ID (`local-cart`) to `/checkouts/{id}`.
   - `RouteTarget.checkout` and `RouteTarget.paymentStatus` reject placeholder/missing checkout IDs and fetch `/api/commerce/checkouts/{checkout_id}` verifying exact checkout ID match.
3. **Active Checkout Parsing (`INT-03` & `INT-07`):**
   - `HostContractNormalizer.unwrapActiveCheckoutPayload` requires explicit `checkout` key presence (`map.containsKey('checkout')`) even when `active == false`, strictly differentiating confirmed `{"active": false, "checkout": null}` from malformed/contradictory payloads (`{"active": false}`, `{"active": true, "checkout": null}`, `{"active": false, "checkout": {...}}`, or missing boolean) and failing closed on invalid payloads.
4. **Reward Identity Separation (`INT-08`):**
   - `HostRewardContext` / `HostRewardContextStore` + `HostPayloadEnrichingDriver` persist distinct `challengeId` and `eligibilityId` through notification scheduling, OS payloads, restart, dispatch, and revalidation. `HostDomainSnapshotAdapter.revalidateForNotification` never substitutes reward UUIDs for `challengeId`, and suppresses reward interventions if authoritative identity is missing or mismatched.

Executed via `flutter test test/engagement_integration/contract_verification_test.dart`: **7/7 passed** (plus **5/5** in `notification_and_navigation_test.dart`).
