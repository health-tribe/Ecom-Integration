# Phase 6B — Performance Benchmark Report

**Environment:** Local macOS ARM64, Python 3.12.16, PostgreSQL 17 (`healthtribe_phase6_backend_test`), FastAPI `TestClient` + live Uvicorn verification on `:8896`  
**Iterations:** 20 sequential runs (`POST /api/recommendations/context` and `GET /api/recommendations/config`)

## 1. Observed Endpoint Latency
| Endpoint | Min (ms) | p50 (ms) | p95 (ms) | Mean (ms) | Max (ms) |
|---|---:|---:|---:|---:|---:|
| `POST /api/recommendations/context` | 35.75 | 44.65 | 64.72 | 71.17 | 539.51 (cold warmup) |
| `GET /api/recommendations/config` | 25.75 | 31.43 | 40.89 | 33.29 | 45.29 |

## 2. Database Query Count & N+1 Prevention
- **Queries per `POST /api/recommendations/context` call:** `15` (`min = 15`, `max = 15`, `mean = 15`)
  - Context gathering (`gather_user_context_batch`) uses batched queries across preferences/onboarding, 14-day nutrition summary + goals, meal plan, grocery list, latest run/trek/hydration, 24h events, suppression state, and open support tickets.
  - Catalog snapshot (`fetch_eligible_catalog_snapshot`) uses 2 batched queries for categories & eligible listings/SKUs/sellers/brands/inventory + 1 batched media query + 1 batched 30-day aggregate CTR query — **zero N+1 per-product or per-category queries**.
- **LLM Call Guard:** `0` Gemini calls executed during deterministic placements (`NUTRITION_INSIGHTS`, `POST_RUN`, `DISCOVER`, `MEAL_PLAN`, `MEAL_IDEAS`, `FITNESS_INSIGHTS`, and keyword-matched `GROCERY_LIST`/`YAP_CHAT`). `gemini-flash-latest` is invoked only when natural-language disambiguation is genuinely required.
