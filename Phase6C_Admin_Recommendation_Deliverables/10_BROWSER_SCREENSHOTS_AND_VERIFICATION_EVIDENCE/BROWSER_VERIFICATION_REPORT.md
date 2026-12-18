# BROWSER SCREENSHOTS AND VERIFICATION EVIDENCE

- **Test Environment:** Isolated Vite dev server on `http://127.0.0.1:4186` (`--strictPort`) + isolated local simulated API on `http://127.0.0.1:18896` driven by `playwright-core` + Google Chrome headless (`1440x920`).
- **Classification:** **Simulated API Browser Verification** (pending Agent B Phase 6B backend routes).
- **Result:** `15/15` automated browser checks **PASSED**, `0` uncaught page errors.

## Screenshot Inventory
1. `01_unauth_redirect.png` — Unauthenticated `/admin?tab=recommendations` redirects to `/auth?next=%2Fadmin%3Ftab%3Drecommendations`.
2. `02_backend_unavailable.png` — Clean `Backend recommendation API unavailable` state when `/api/admin/stage3/recommendations/*` returns `404`.
3. `03_token_refresh_and_overview.png` — Expired token triggers single-flight `POST /api/auth/refresh` (`refreshPostCount=1`), renders Recommendation Control Centre Overview.
4. `04_catalogue_mapping.png` — Canonical category & attribute mapping table bound to real commerce category IDs.
5. `05_context_rules_and_ai_resolver.png` — Context-to-category rules and AI Category Resolver governance card.
6. `06_eligibility_and_privacy.png` — Locked mandatory backend gates, product/brand/SKU/listing/partner selectors, and privacy exclusions.
7. `07_ranking_policy.png` — Ranking weights summing to 100%, thresholds, diversity caps, and `0% Locked` paid influence.
8. `08_placements_and_campaigns.png` — Per-placement controls and sponsored campaign management.
9. `09_simulation_preview.png` — Synthetic profile preview showing selected categories, ranked eligible products, excluded unapproved products, and `simulated_only: true / live_side_effects: false`.
10. `10_maker_self_approval_blocked.png` — Maker `maker-1` sees `Self-approval blocked (same maker)` with `Approve` disabled.
11. `11_checker_approve_and_publish.png` — Distinct checker `checker-2` approves & publishes v2; verified `/api/recommendations/effective-policy` reflects `published_version: 2`.
12. `12_analytics_and_attribution.png` — Analytics & attribution dashboard with Organic vs Sponsored separation, Recharts chart, and `Unavailable` vs `0`.
13. `13_roles_and_kill_switches.png` — Independent Master / AI Resolver / Sponsored kill switches and session capabilities.
14. `14_partner_isolation.png` — `partner_viewer` scoped exclusively to `seller-partner-a` analytics and campaigns; Partner B & organic health data absent.
15. `15_version_conflict_409.png` — HTTP `409` version conflict banner preserves unsaved draft changes in memory.
