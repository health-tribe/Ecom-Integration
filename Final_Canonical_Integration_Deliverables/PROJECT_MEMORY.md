# HEALTH TRIBE PROJECT MEMORY (CANONICAL CLOSURE CHECKPOINT)

## Canonical Stack Runtime & Isolation Architecture
- **Canonical Backend:** `canonical_repositories/backend` (`integrate/canonical-full-stack-closure @ 1852bba`), FastAPI on `0.0.0.0:8891` (Mac LAN `http://192.168.1.16:8891`), PG17 database `healthtribe_canonical_final_test` (`public=233`, `support=52`, `auth=1`).
- **Canonical Web Admin:** `canonical_repositories/admin` (`integrate/stage5-final-admin @ 4644516`), Vite SPA on `http://127.0.0.1:4176` proxying `VITE_API_BASE_URL=http://127.0.0.1:8891`.
- **Canonical Flutter App:** `canonical_repositories/app` (`fix/p0-ai-quality-regression @ 9e46930`), iOS release installed on `Admin’s iPhone` (`com.healthtribe.app`, `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://192.168.1.16:8891`, `NSAllowsLocalNetworking=true`).
- **Agent 1 Isolation Preserved:** QA ports `8765`, `4173`, `4175` and `healthtribe_test` untouched.

## Critical Contracts Enforced
1. **Gemini Model & Error Parity:** `gemini-flash-latest` via `v1beta` (`HttpOptions(api_version="v1beta", timeout=15000)`, `max_retries=1`). `main.py` preserves `model`, `simulated_inference`, `simulated_qa_inference`, `source_mode`, `retryable`, and `latest_plan` in both `error` and `detail` for `AI_SERVICE_UNAVAILABLE` and `MEAL_PLAN_VERSION_CONFLICT`.
2. **Health Sync Provenance:** `HealthSyncHubRequest.recording_method` defaults to `"unknown"`; `verified + manual <= total` enforced (`422`); `verified + manual + unknown_aggregate == total`. Missing recording metadata never promotes to verified. No hardware cryptographic attestation implemented.
3. **Meal Plan Concurrency:** Existing server plan mutations require mandatory `expected_version` (`HTTP 409 MEAL_PLAN_VERSION_CONFLICT` if missing/stale/mismatch, `HTTP 200 idempotent_replay: true` on identical replay). Flutter `SevenDayMealPlan` tracks `lastSyncedServerVersion` and sends `'expected_version': lastSyncedServerVersion ?? 0`.
4. **Support & Stage 3 Auth Rules:** Support admin routes require a principal grant (`support.actor_role_grants` or built-in `_SYSTEM_OPS_ID = 00000000-0000-4000-8000-000000000001`), customer callbacks require `contact_ref = f"cref-{user_id}"`, ticket message visibility uses `"CUSTOMER_PUBLIC"`, and Stage 3 approvals require `expected_version_lock` + `reason`.
5. **Financial & Scope Invariants:** `1 Gold = 1,000 Silver = INR 1` (`silver_per_gold=1000`, `paise_per_gold=100`), official running rewards disabled, Figma Trek/Gulp/Poke/Ping/Buddy deferred pending design approval.
