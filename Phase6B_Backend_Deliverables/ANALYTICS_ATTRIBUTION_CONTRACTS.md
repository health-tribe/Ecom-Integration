# Phase 6B — Analytics & Attribution Contracts

## 1. Deduplicated Event Schema (`POST /api/recommendations/events`)
- **Required fields:** `client_event_id` (UUID), `decision_id` (UUID), `event_type`, `placement`.
- **Supported `event_type` values:**
  - `IMPRESSION`
  - `CATEGORY_CLICK`
  - `PRODUCT_CLICK`
  - `DISMISSAL`
  - `NOT_INTERESTED`
  - `ADD_TO_CART_ATTRIBUTION`
  - `CONFIRMED_CONVERSION_ATTRIBUTION`
- **Deduplication rules:**
  - Primary key: `(user_id, client_event_id)`.
  - Item-level semantic dedupe: `(user_id, decision_id, COALESCE(recommendation_id, zero-uuid), event_type)` for `IMPRESSION`, `DISMISSAL`, `NOT_INTERESTED`, and `CONFIRMED_CONVERSION_ATTRIBUTION`.
  - Duplicate submissions return `deduplicated: true` without creating duplicate rows.

## 2. Ledger Separation & Attribution Verification
- Attribution rows are stored strictly in `public.recommendation_events`, completely isolated from `public.commerce_orders`, `public.commerce_cart_items`, and `public.coin_transactions`.
- `ADD_TO_CART_ATTRIBUTION`: checks `public.commerce_cart_items` ownership (`attribution_verified = true/false`).
- `CONFIRMED_CONVERSION_ATTRIBUTION`: checks `public.commerce_orders` ownership and paid status (`PAID`, `PACKED`, `SHIPPED`, `DELIVERED`) read-only. Never creates orders or infers payment success.

## 3. Privacy-Safe Admin Reporting (`GET /api/admin/stage3/recommendations/analytics`)
- Aggregates across `by_placement`, `by_category`, `by_campaign`, `by_product`, and `by_brand`.
- Filterable by `days`, `placement`, `brand_id`, and `category_id`.
- Raw nutrition diaries, GPS routes, medical details, and private YAP transcripts are rejected (`HTTP 422 PRIVACY_SENSITIVE_FIELD_FORBIDDEN`) at ingestion and never stored or exposed in analytics.
