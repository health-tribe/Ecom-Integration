# Phase 6 Shared API Contract — Backend to Flutter (Agent A) & Web Admin (Agent C)

**Authoritative Writer:** Agent B (Canonical Backend)  
**Contract Version:** `1.0.0`  
**Baseline:** `integrate/canonical-full-stack-closure` (`378ee5faf987f3c05472733107ea18e137638640`, tag `rc/final-application-consolidation-20261218`)

## Customer Endpoints
- `GET /api/recommendations/config` — Runtime recommendation configuration, placement flags (all commercial placements default to disabled until published), caps, consent state, and support suppression flag.
- `POST /api/recommendations/context` — Layered contextual recommendation pipeline (Context Gathering -> Category Identification -> Authoritative Eligibility & Safety -> Explainable Ranking -> Engagement Delivery Caps/Suppression). Always degrades gracefully (`200 OK`, `items: []`, `degraded: true` or `suppressed: true`) on empty catalog, consent withdrawal, open complaints, or kill switch.
- `POST /api/recommendations/events` — Deduplicated telemetry (`IMPRESSION`, `CATEGORY_CLICK`, `PRODUCT_CLICK`, `DISMISSAL`, `NOT_INTERESTED`, `ADD_TO_CART_ATTRIBUTION`, `CONFIRMED_CONVERSION_ATTRIBUTION`). Rejects private health records (`HTTP 422`) and verifies `order_id` ownership for confirmed conversion attribution without mutating order ledgers.

## Preserved & Hardened Endpoints
- `GET/POST/PUT/DELETE /api/nutrition/saved-meals*` — Added optimistic `version` / `expected_version` conflict protection (`409`) and canonical ownership hardening.
- `GET/POST/DELETE /api/nutrition/meal-plans*` — Preserved versioned 7-day plans + meal-swap grocery recalculation metadata.
- `GET/POST/DELETE /api/nutrition/grocery-lists*` & `PATCH /api/nutrition/grocery-lists/{plan_id}/items` — Hardened with persistent checklist item toggle, optimistic `version` / `expected_version` (`409`), idempotent `submission_id`, and recalculation from meal swaps.
- `GET/PUT/DELETE /api/nutrition/personalization/preferences` — Added commercial recommendation consent controls, `dismissed_categories`, and personalisation signal reset/delete (`DELETE /api/nutrition/personalization/preferences`).
- `GET /api/health/food-recommendations` — Preserved untouched as expert-authored domain.

## Admin Namespace (`/api/admin/stage3/recommendations`)
Reuses Stage 3 RBAC (`stage3.recommendation.*`), dual-control Maker-Checker (`DRAFT` -> `IN_REVIEW` -> `APPROVED` -> `PUBLISHED`), immutable published versions, kill switches, and `stage3_config_audit_log`.

## Fixtures
See [fixtures/](file:///Users/nirmalapanchole/health-tribe-integrations/phase6_contracts/fixtures/) for synthetic request/response payloads across customer placements, events, and admin governance.
