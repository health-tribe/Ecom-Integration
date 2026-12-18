# CONFIGURATION AND POLICY LIFECYCLE REPORT

## 1. Stage 3 Versioned Architecture Reuse
`RecommendationsManager.tsx` and `src/services/recommendations-admin.ts` follow the exact Stage 3 immutable policy model established in `src/services/stage3-config.ts` and backend `routers/stage3_admin.py`:
- **Statuses:** `DRAFT`, `IN_REVIEW`, `APPROVED`, `SCHEDULED`, `PUBLISHED`, `CHANGES_REQUESTED`, `REJECTED`, `ROLLED_BACK`, `ARCHIVED`.
- **Safe Default:** `createDefaultPolicyPayload()` initializes `master_enabled: false`, `ai_resolver_enabled: false`, `sponsored_enabled: false`, and all placements disabled (`enabled: false`) until explicitly approved and published.
- **Draft Isolation:** Edits mutate only local React draft state (`draftPayload`) and persist only to `DRAFT` / `CHANGES_REQUESTED` records via `POST /policies` or `PUT /policies/{id}`. Unpublished drafts never affect published Flutter client endpoints.

## 2. Optimistic Concurrency & `409` Conflict Handling
- Every draft update (`PUT /policies/{id}`), lifecycle transition (`submit`, `approve`, `reject`, `publish`, `rollback`), and kill-switch toggle sends `expected_version_lock`.
- On HTTP `409 Conflict`, `RecommendationsManager.tsx` preserves `draftPayload` and `isDirty` in memory, surfaces the conflict alert banner (`Version conflict (409)`), and provides an explicit `Reload server version` action so edits are never silently overwritten.

## 3. Validation Gates Enforced Prior to Save
- `validateCategoryMappings()`: Requires `category_id` to exist in canonical `/api/admin/commerce/categories` and requires a non-empty `reason_code`.
- `validateRankingPolicy()`: Enforces `relevance + preference + recency + availability === 100%`, `min_relevance_score` & `confidence_threshold` in `[0, 1]`, `commercial_max_weight` in `[0, 30]`, `organic_paid_influence_pct === 0`, and diversity caps `>= 1`.
- `validatePlacementConfig()`: Enforces card caps, non-negative frequency/cooldown, expiry `>= 1h`, allowlisted `approved_cta_destination`, non-clinical `approved_explanation_template`, and mandatory `sponsorship_label` when `max_sponsored_cards > 0`.
- `validateSponsoredCampaign()`: Requires canonical `partner_id` and `brand_id`, mandatory `sponsorship_label`, `GENERIC_BROWSING_INTEREST_ONLY` audience scope, `health_targeting_blocked: true`, and blocks clinical keywords.
