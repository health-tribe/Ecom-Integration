# Phase 6B — Canonical Recommendation Intelligence Engine Architecture

**Baseline:** `integrate/canonical-full-stack-closure` (`378ee5faf987f3c05472733107ea18e137638640`, tag `rc/final-application-consolidation-20261218`)  
**Branch:** `feature/phase6-recommendation-intelligence`  
**Worktree:** `/Users/nirmalapanchole/health-tribe-phase6-backend`  
**Isolated DB:** `healthtribe_phase6_backend_test` | **Isolated Port:** `8896`

## 1. Layered Decision Pipeline

Every customer context request (`POST /api/recommendations/context`) and admin dry-run (`POST /api/admin/stage3/recommendations/simulate`) flows through five deterministic-first, fail-closed layers:

```
Request (placement, session_id, timezone, optional explicit_query / meal_plan_id / grocery_ingredients / run_session_id)
  │
  ▼
[Layer 1] Context Gathering (repositories/recommendations.py :: gather_user_context_batch)
  ├─ Reads: nutrition_personalization_preferences, user_onboarding, nutrition_diary (14d), nutrition_goals,
  │         nutrition_meal_plans, nutrition_grocery_lists, running_sessions, trek_sessions,
  │         gulp_hydration_profiles, recommendation_events (24h), recommendation_user_suppression_state,
  │         support.tickets (open complaint check)
  └─ Observation classification: RECORDED | ESTIMATED | MISSING | STALE
  │
  ▼
[Layer 5 Pre-Gates] Delivery Policy & EngagementCoordinator Alignment
  ├─ Stage 3 `recommendation` policy (`master_enabled`, `placements[placement].enabled`)
  ├─ User consent (`personalization_enabled`, `commercial_recommendations_enabled`, `personalization_consent_granted`)
  ├─ Customer Care suppression (`support.tickets` unresolved statuses -> `OPEN_SUPPORT_COMPLAINT`)
  ├─ Engagement policy (`quiet_hours_start/end`, `fatigue_adaptation_enabled`, `session_cap`, `daily_cap`)
  └─ If suppressed -> return 200 OK (`suppressed=true`, `items=[]`)
  │
  ▼
[Layer 2] Category Requirement Identification (services/recommendation_engine.py :: _identify_category_candidates)
  ├─ Deterministic rules first (nutrient gaps only from RECORDED trends+goals, grocery keyword map, post-run window, fitness focus)
  ├─ Bounded AI (`gemini-flash-latest` via `services/nutrition_ai.py`) ONLY for natural-language `YAP_CHAT` / unmapped grocery terms
  └─ AI output restricted to `{category_slug, reason_code, confidence}` — never selects SKUs, brands, sellers, prices, or rank
  │
  ▼
[Layer 3] Authoritative Eligibility & Safety Filtering (_passes_eligibility_and_safety)
  ├─ Catalog read-only snapshot reuses `_ACTIVE_CATEGORY_TREE_CTE` & `_ELIGIBLE_LISTING_WHERE` (`commerce_catalog.py`)
  ├─ Stock > 0, selling_price > 0, admin seller/category/product allowlists & exclusions
  ├─ Dietary exclusions (`vegetarian`, `eggetarian`, `vegan`) & allergy/intolerance checks
  └─ Fail-closed: missing safety/allergen metadata on consumables suppresses product (`MISSING_SAFETY_METADATA`)
  │
  ▼
[Layer 4] Explainable Matching, Ranking & Diversity (_score_and_rank_products)
  ├─ Separate weighted terms: relevance (0.45) + user_suitability (0.25) + availability (0.15) + quality (0.10) + commercial_sponsorship (0.05)
  ├─ Minimum confidence (`0.55`) & minimum relevance (`0.40`) enforced BEFORE sponsorship boost
  ├─ Category & brand diversity caps (`diversity_max_per_category=2`, `diversity_max_per_brand=2`)
  └─ Approved reason rendered strictly from `approved_reason_templates` + explicit `sponsorship_disclosure`
```

## 2. Domain Separation & Preserved Invariants
- **Expert Food Recommendations:** `GET /api/health/food-recommendations` (`routers/health.py`) remains completely separate and untouched.
- **Commerce Ownership:** Read-only consumption of `commerce_products`, `commerce_skus`, `commerce_categories`, `commerce_brands`, `commerce_sellers`, `commerce_seller_listings`, `commerce_inventory_balances`. Zero Shopify writes, checkout, payment, or inventory mutations.
- **Currency & Rewards Invariants:** `1 Gold = 1,000 Silver = INR 1`; official running rewards disabled; saving nutrition or viewing recommendations creates zero diary rows, challenge completions, XP, coins, or orders.
- **Tribe Privacy Boundary:** `personal_tribe_key` is never used as an advertising segment; no cross-account user-specific learning.
