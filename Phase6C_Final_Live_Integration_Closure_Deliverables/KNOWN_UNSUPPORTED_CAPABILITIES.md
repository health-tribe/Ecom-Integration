# Known Unsupported Capabilities (Explicitly Disabled / Pending Agent B Contract)

1. **Draft Reject / Request Changes (`POST /api/admin/stage3/recommendations/policies/{id}/reject`):**
   - Not exposed in Agent B's `routers/recommendations_admin.py`.
   - Web Admin renders `Reject (Pending Agent B)` disabled in `RecApprovalsVersionsPanel.tsx` and instructs reviewers to supersede via a new draft.
2. **Analytics CSV / JSON Export (`GET /api/admin/stage3/recommendations/analytics/export`):**
   - Not exposed in Agent B's `routers/recommendations_admin.py`.
   - Web Admin renders `Export CSV (Pending Agent B)` disabled in `RecAnalyticsPanel.tsx`.
3. **Standalone Non-Policy Global / AI / Sponsored Kill Switch Endpoints (`POST /api/admin/stage3/recommendations/kill-switch`):**
   - Backend provides policy-level kill switches (`POST /policies/{policy_id}/kill-switch`) rather than standalone feature-scoped switch routes.
   - Web Admin binds live kill switches strictly per policy and documents `master_enabled` / `ai_category_classifier_enabled` as governed via policy payloads.
4. **Analytics Unique Users & Attributed GMV:**
   - Not returned in `RecommendationAnalyticsResponse` from `GET /api/admin/stage3/recommendations/analytics`.
   - Web Admin renders both explicitly as `Unavailable (Not in contract)` and never fabricates figures.
5. **Organic vs Sponsored Aggregate Split in `totals`:**
   - `GET /analytics` returns combined `totals` plus campaign-level rows in `by_campaign`.
   - Web Admin displays aggregate `totals` separately from `Sponsored campaign telemetry vs total aggregate` summed from `by_campaign` rather than guessing an uncontracted organic subtraction.
6. **Non-`super_admin` Partner-Scoped Analytics ACLs:**
   - Backend raises `HTTP 403 PARTNER_ANALYTICS_SCOPING_UNAVAILABLE` for seller/partner actors who lack `super_admin`. Web Admin surfaces this backend error clearly.
