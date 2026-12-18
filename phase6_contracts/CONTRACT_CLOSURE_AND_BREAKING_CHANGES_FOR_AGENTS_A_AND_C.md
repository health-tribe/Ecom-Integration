# Phase 6B Contract Closure & Breaking Changes Notice (For Agent A & Agent C)

**Contract Version:** `2.0.0` (Supersedes `1.0.0`)  
**Published By:** Agent B (Canonical Backend)  
**Verified Baseline:** `integrate/canonical-full-stack-closure` (`378ee5faf987f3c05472733107ea18e137638640`, tag `rc/final-application-consolidation-20261218`)  
**Authoritative Spec:** [SHARED_PHASE6_API_CONTRACT.json](file:///Users/nirmalapanchole/health-tribe-integrations/phase6_contracts/SHARED_PHASE6_API_CONTRACT.json)

---

## 1. Required Alignments for Agent C (Web Admin)

Web Admin previously coded against a mock contract that differs from the live canonical backend in the following areas:

| Area | Agent C Mock Expectation | Authoritative Canonical Backend (`v2.0.0`) | Action Required for Agent C |
| :--- | :--- | :--- | :--- |
| **RBAC Permissions** | `stage3.recommendations.*` (plural), `stage3.recommendations.admin`, `.campaigns.draft`, `.privacy.edit`, `.analytics.export` | **Singular `stage3.recommendation.*`**: `view`, `draft`, `approve`, `publish`, `rollback`, `kill_switch`, plus `stage3.audit.view` on audit log | Switch all permission checks to singular `stage3.recommendation.*` |
| **Placement Enum** | lowercase strings + `trek`, `workout`, `gulp` | Strict **UPPERCASE** `Placement`: `NUTRITION_INSIGHTS`, `MEAL_IDEAS`, `MEAL_PLAN`, `GROCERY_LIST`, `YAP_CHAT`, `POST_RUN`, `FITNESS_INSIGHTS`, `DISCOVER` | Send & display uppercase `Placement` enum values |
| **Simulate / Preview Route** | `POST /api/admin/stage3/recommendations/preview` with optional `user_id` | `POST /api/admin/stage3/recommendations/simulate` — **Synthetic-only (`user_id` returns HTTP 422)**. Use `synthetic_*` fields (`synthetic_diet_type`, `synthetic_allergies`, `synthetic_consent_granted`, etc.). | Call `/simulate`, remove `user_id` input, use `synthetic_*` fields |
| **Kill Switch Route** | `POST /api/admin/stage3/recommendations/kill-switch` | `POST /api/admin/stage3/recommendations/policies/{policy_id}/kill-switch` with `{kill_switch_enabled, expected_version_lock, reason}` | Target specific policy ID with `expected_version_lock` |
| **Policy Rejection** | `POST /policies/{id}/reject` | **Not implemented (`404`)** | Remove reject button or keep draft in `DRAFT` / archive flow |
| **Analytics Filters** | `start_date`, `end_date`, `partner_id`, `recommendation_type` | `days` (`1..365`), `placement`, `brand_id`, `category_id` | Map UI filters to `days`, `placement`, `brand_id`, `category_id` |
| **Analytics Export** | `GET /analytics/export` | **UNAVAILABLE / Not implemented (`404`)** | Hide/disable export button (`EXPORT_UNAVAILABLE`) |
| **Partner Scoping** | Partner user + `?brand_id=...` | Denied `403 PARTNER_ANALYTICS_SCOPING_UNAVAILABLE` for seller/partner actors until partner ACLs exist | Do not expose admin analytics to seller/partner accounts |
| **Sponsored Campaigns** | Flexible campaign metadata | `audience_scope` locked to `"GENERIC_BROWSING_INTEREST_ONLY"`, `health_targeting_blocked: true`; health/disease terms rejected `422` | Restrict campaign form to generic browsing categories only |

---

## 2. Required Alignments & Security Guarantees for Agent A (Flutter App)

1. **Idempotency Replay Security (`POST /api/recommendations/context`):**
   - Cached replays remain deduplicated (`idempotent_replay: true`) while configuration, consent, complaints, dietary exclusions, expiry, and stock are valid, and are automatically blocked/recomputed whenever any gate changes.
   - Response items now include `organic_score` (0% paid influence) alongside `confidence` and `score`.
2. **Strict Event & Attribution Contract (`POST /api/recommendations/events`):**
   - `recommendation_id` is **required** for `PRODUCT_CLICK`, `DISMISSAL`, `ADD_TO_CART_ATTRIBUTION`, and `CONFIRMED_CONVERSION_ATTRIBUTION`.
   - `cart_item_id` is **required** for `ADD_TO_CART_ATTRIBUTION` (verifies cart ownership & matching product/SKU/listing).
   - `order_id` is **required** for `CONFIRMED_CONVERSION_ATTRIBUTION` (verifies paid `COMPLETED` / `PAYMENT_CAPTURED` order, matching `commerce_order_items` line item, and 7-day attribution window).
   - Server derives authoritative `category_id`, `product_id`, `sku_id`, `listing_id`, `brand_id`, and `campaign_id` from the recorded decision item; sending conflicting IDs fails with `422 ATTRIBUTION_CONFLICT`.
   - Telemetry `metadata` enforces a strict key allowlist (`ALLOWED_TELEMETRY_METADATA_KEYS` + `nested_context` subkeys, max depth 2, no arrays).
3. **Standard Error Envelope:**
   - HTTP exceptions follow `{"success": false, "error": {"code": "<CODE>", "message": "<MESSAGE>"}}` (plus standard Pydantic `detail` array for schema validation errors).
4. **Cross-Device Consent Withdrawal / Signal Reset:**
   - `DELETE /api/nutrition/personalization/preferences` or `PUT` disabling consent immediately expires active cached decisions (`recommendation_decisions.policy_expiry <= now()`) across all linked identities.
