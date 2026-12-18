# ANALYTICS AND ATTRIBUTION REPORT

## 1. Metrics & Dimensions Implemented (`RecAnalyticsPanel.tsx`)
- **Aggregate Metrics:** Impressions, Unique users, Product clicks, Category clicks, CTR (`%`), Add-to-cart attribution, Confirmed purchase attribution, Dismissals, Recommendation opt-outs, Repeat engagements, Attributed GMV (INR).
- **Breakdowns:** Placement performance, Category performance (organic), and Authorised Partner/Brand performance.
- **Organic vs Sponsored Separation:** Rendered in separate KPI summary grids (`Organic relevant recommendations (aggregate)` vs `Sponsored recommendations (separately attributed)`), separate placement badges (`ORGANIC` vs `SPONSORED`), and filterable via `recommendation_type` (`ALL` / `ORGANIC` / `SPONSORED`).

## 2. Unavailable vs Zero Value Integrity
- `formatMetricValue()` in `src/services/recommendations-admin.ts` maps `null | undefined | NaN` strictly to `"Unavailable"` with an `Unavailable` badge, while numeric `0` renders `"0"` (`"₹0"` for INR).
- When the analytics endpoint fails or returns `data_status: "UNAVAILABLE"`, the panel displays an explicit unavailable warning, clears metric cards, and disables CSV export (`disabled={!canExport || isUnavailable}`) so conversion data is never fabricated.

## 3. RBAC, Partner Scoping & Export Safety
- `partner_admin` and `partner_viewer` roles are locked to `partnerIds` from `useAuth()`, `recommendation_type` is forced to `SPONSORED`, organic summary & organic category breakdown tables are hidden, and `by_partner_brand` returns only matching `partner_id` rows.
- CSV export invokes `GET /api/admin/stage3/recommendations/analytics/export` (`api.downloadBlob`), requires `rec.analytics.export` capability, and transmits only aggregate filter parameters—never user IDs or health attributes.
