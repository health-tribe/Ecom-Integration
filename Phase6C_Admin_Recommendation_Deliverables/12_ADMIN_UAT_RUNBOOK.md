# ADMIN UAT RUNBOOK — PHASE 6C RECOMMENDATIONS

## Prerequisites
- Canonical or isolated Web Admin running on a dedicated dev port (e.g., `http://127.0.0.1:4186`).
- Valid Admin / Maker / Checker / Partner credentials on backend (once Agent B mounts `/api/admin/stage3/recommendations/*`).

## UAT Checklist
1. **Access & Fail-Closed RBAC:**
   - Unauthenticated visit to `/admin?tab=recommendations` redirects to `/auth?next=%2Fadmin%3Ftab%3Drecommendations`.
   - User lacking Stage 3 permissions sees `Access denied`.
2. **Backend Unavailable State (Pre-Agent B):**
   - Verify `Backend recommendation API unavailable` notice renders without fake KPI numbers.
3. **Overview & Default Safety:**
   - Confirm `Master status: OFF` by default until approved and published.
4. **Canonical Category Mapping:**
   - Verify category dropdown lists real canonical categories from `/api/admin/commerce/categories` (no free-text IDs).
5. **Context Rules & AI Resolver:**
   - Verify all 6 domains can be mapped; confirm AI Resolver stays `OFF` until approved and only outputs allowlisted `category_id`s.
6. **Eligibility, Safety & Privacy:**
   - Confirm the 6 mandatory backend safety gates are locked (`Required`) and sensitive data exclusions list private YAP transcripts and raw health records.
7. **Ranking Policy Validation:**
   - Attempt weights summing to `!= 100%` -> verify save is blocked; confirm paid influence in organic rank is `0% Locked`.
8. **Synthetic Preview:**
   - Run preview for `Grocery list ingredient request`, `Consent withdrawn`, `Open complaint`, and `No available matching products`; confirm `simulated_only: true` and `live_side_effects: false`.
9. **Maker-Checker & Rollback:**
   - Submit draft as Maker -> confirm Maker cannot self-approve (`Approve` disabled).
   - Log in as distinct Checker -> Approve -> Publish -> verify audit log records both actors and reasons.
10. **Analytics & Partner Isolation:**
    - Confirm Organic and Sponsored totals are separate, `Unavailable` is distinct from `0`, and `partner_viewer` sees only own partner's sponsored data.
