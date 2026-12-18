# API CONTRACT INTEGRATION REPORT

## 1. Contract Ownership & Discovery Status
- **Authoritative Backend Contract Owner:** Agent B (`~/health-tribe-integrations/phase6_contracts/`).
- **Discovery Finding (2026-12-18):** Neither `~/health-tribe-integrations/phase6_contracts/` nor `/api/admin/stage3/recommendations/*` exists in `canonical_repositories/backend` at checkpoint time.
- **Canonical Existing Endpoints Wired Today:**
  - Auth & Session: `GET /api/auth/session`, `POST /api/auth/refresh` (via `src/lib/api-client.ts` single-flight refresh & `authGeneration` abort controllers).
  - Stage 3 RBAC: `GET /api/admin/stage3/me/permissions`.
  - Canonical Commerce Catalogue:
    - `GET /api/admin/commerce/categories`
    - `GET /api/admin/commerce/categories/{categoryId}/attributes`
    - `GET /api/admin/commerce/brands`
    - `GET /api/admin/commerce/sellers`
    - `GET /api/admin/commerce/products` (with fallback to `GET /api/admin/commerce/product-approvals`)
    - `GET /api/admin/commerce/products/{productId}/skus`
    - `GET /api/admin/commerce/listings`

## 2. Proposed Phase 6B Namespace (`/api/admin/stage3/recommendations`)
`src/services/recommendations-admin.ts` targets the proposed contract endpoints and awaits Agent B final contract confirmation in `~/health-tribe-integrations/phase6_contracts/`:
- `GET /api/admin/stage3/recommendations/overview`
- `GET /api/admin/stage3/recommendations/policies`
- `POST /api/admin/stage3/recommendations/policies`
- `PUT /api/admin/stage3/recommendations/policies/{policyId}`
- `POST /api/admin/stage3/recommendations/policies/{policyId}/submit`
- `POST /api/admin/stage3/recommendations/policies/{policyId}/approve`
- `POST /api/admin/stage3/recommendations/policies/{policyId}/reject`
- `POST /api/admin/stage3/recommendations/policies/{policyId}/publish`
- `POST /api/admin/stage3/recommendations/policies/{policyId}/rollback`
- `POST /api/admin/stage3/recommendations/kill-switch`
- `POST /api/admin/stage3/recommendations/preview`
- `GET /api/admin/stage3/recommendations/analytics`
- `GET /api/admin/stage3/recommendations/analytics/export`
- `GET /api/admin/stage3/recommendations/audit-log`

## 3. Production Safety vs Development Simulation Separation
- **Production Builds (`vite build`):** Strictly calls live endpoints via `api-client.ts`. If `/api/admin/stage3/recommendations/*` returns `404`/`501`/`502`/`503`, UI renders an explicit `Backend recommendation API unavailable` state with zero fake metrics. `src/dev/recommendations-dev-fixtures.ts` is dynamically imported only inside `if (import.meta.env.DEV)` and verified absent from `dist/`.
- **Simulated Verification:** Playwright E2E and Vitest runs used mock/simulated Phase 6B responses (`:18896` and `vi.spyOn`) and are explicitly classified as **Simulated Verification**, pending Agent B contract delivery and live integration against `:8891`.
