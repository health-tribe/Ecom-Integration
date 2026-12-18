# Phase 6B — Admin Policy & Analytics Attribution Contracts

## 1. Stage 3 Recommendation Governance (`/api/admin/stage3/recommendations`)
- Reuses `public.stage3_config_policies`, `public.stage3_config_audit_log`, `core/stage3_rbac.py` (`stage3.recommendation.*`), and dual-control Maker-Checker (`assert_maker_checker`).
- Lifecycle: `DRAFT` -> `IN_REVIEW` (`/submit`) -> `APPROVED` (`/approve`, independent reviewer) -> `PUBLISHED` (`/publish`, independent publisher; atomically supersedes prior `PUBLISHED`).
- Unpublished drafts (`DRAFT`, `IN_REVIEW`, `APPROVED`) NEVER affect `GET /api/recommendations/config` or `POST /api/recommendations/context`.
- Published rows are immutable at PostgreSQL trigger level (`trg_stage3_policy_immutability`); rollback and immediate kill switches (`POST /policies/{id}/kill-switch`) bump `stage3_runtime_epoch` for instant cache invalidation across workers.
- All 8 commercial placements and `master_enabled` default to `false` until explicitly published.

## 2. Analytics & Attribution Contract
- Event types: `IMPRESSION`, `CATEGORY_CLICK`, `PRODUCT_CLICK`, `DISMISSAL`, `NOT_INTERESTED`, `ADD_TO_CART_ATTRIBUTION`, `CONFIRMED_CONVERSION_ATTRIBUTION`.
- Deduplication: `UNIQUE (user_id, client_event_id)` plus `UNIQUE (user_id, decision_id, COALESCE(recommendation_id, zero-uuid), event_type)` for `IMPRESSION`, `DISMISSAL`, `NOT_INTERESTED`, `CONFIRMED_CONVERSION_ATTRIBUTION`.
- Attribution separation:
  - `ADD_TO_CART_ATTRIBUTION`: verifies `cart_item_id` in `public.commerce_cart_items` owned by `user_id` read-only (`attribution_verified`).
  - `CONFIRMED_CONVERSION_ATTRIBUTION`: verifies `order_id` in `public.commerce_orders` owned by `user_id` with `status IN ('PAID', 'PACKED', 'SHIPPED', 'DELIVERED')` read-only. Never creates fake orders or mutates wallet/order ledgers.
- Admin reporting (`GET /api/admin/stage3/recommendations/analytics`): filterable by `days`, `placement`, `brand_id`, `category_id`; grouped by `placement`, `category`, `campaign`, `product`, and `brand`.
