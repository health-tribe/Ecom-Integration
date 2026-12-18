# Phase 6B — Final Regression Report

**Execution Date:** 2026-12-18  
**Branch / Commit:** `feature/phase6-recommendation-intelligence` (`e95c37d`)  
**Baseline:** `378ee5faf987f3c05472733107ea18e137638640` (`rc/final-application-consolidation-20261218`)  
**Database:** `healthtribe_phase6_backend_test` (isolated PostgreSQL 17 clone)  
**Live Server Port Verified:** `8896` (`1,087` OpenAPI paths)

## 1. Consolidated 22-Suite Run (`99 passed, 8 skipped, 0 failed` in `39.59s`)
- `tests/test_phase6_recommendation_intelligence.py` (`4/4` passed):
  - `test_01_saved_nutrition_hardening_and_recalculation` (saved meals optimistic version/idempotency, grocery checklist `PATCH`, meal-swap recalculation, account isolation, delete)
  - `test_02_governance_safety_ranking_suppression_and_ai_boundaries` (default disabled placements, Maker-Checker 403 self-approval, draft isolation, allergy/missing-metadata/vegetarian safety exclusions, sponsored disclosure, bounded `gemini-flash-latest` YAP classifier, event deduplication, 422 privacy guard, read-only order attribution, Customer Care ticket suppression, consent withdrawal, kill switch, analytics, simulate, preserved `/api/health/food-recommendations`)
  - `test_03_performance_latency_and_bounded_query_count` (bounded `<=18` DB queries, zero N+1)
  - `test_04_degradation_stale_missing_rollback_and_partner_scoping` (`STALE`/`MISSING` observation states, `allowed_seller_ids` scoping, empty/unavailable catalog graceful degradation `200 OK`, rollback & audit log)
- `tests/test_canonical_final_closure.py` (`6/6` passed)
- `tests/test_stage3_dynamic_configuration.py` (`9/9` passed, including `20261217_01` disposable DB up/down roundtrip)
- `tests/test_klik_your_meal_challenge.py` (passed)
- `tests/test_phase4_health_media.py` (passed)
- `tests/test_gulp_hydration_closure.py` (passed)
- `tests/test_running_integrity.py`, `test_running_phase5_e2e.py`, `test_running_ucge_rewards.py`, `test_running_ucge_rules.py`, `test_running_ucge_sync.py` (all passed)
- `tests/test_trek_full_stack.py` (passed)
- `tests/test_tribe_personalisation_and_seeding.py`, `test_buddy_ping_poke_e2e.py` (all passed)
- `tests/test_w1_currency_valuation.py`, `test_ucge_final_closure.py`, `test_ucge_currency_config.py`, `test_ucge_phase3_wallet.py` (all passed)
- `tests/test_auth_canonical_response_contract.py`, `test_auth_dependency_security_behavior.py` (all passed)
- `tests/test_commerce_integration_m1_schema.py`, `test_commerce_integration_m1_repository.py`: `13 passed, 8 skipped` (3 gated on `HT_RUN_M1_PG_TESTS=1`/sibling `Ecom-Integration` folder; 5 gated on hardcoded `db_name == 'healthtribe'`).

## 2. Pre-Existing Unrelated Test Harness Constraints Documented
When run against `healthtribe_phase6_backend_test` (instead of `healthtribe` / `healthtribe_test`), the following pre-existing test files enforce hardcoded database names or environment secrets unrelated to Phase 6:
- `tests/test_commerce_phase1a.py` & `tests/test_commerce_phase1g.py`: `apply_commerce_phase1a_migration.py` asserts `db_name == 'healthtribe_test'`.
- `tests/test_commerce_integration_host_http.py`: `setUp` asserts `current_database() == 'healthtribe'`.
- `tests/test_commerce_phase1f.py`: fails on duplicate seeded seller code `p1f-s2` in cloned baseline DB.
- `tests/test_deployed_routes_v1_support_features.py`: auth, categories, chat, tickets, and attachment AV scan passed; deep-link assertion failed (`403`) due to unset `HT_SUPPORT_DEEP_LINK_SECRET` mismatch in local test environment.
