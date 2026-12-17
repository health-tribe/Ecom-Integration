# WINDOWS BACKEND IMPLEMENTATION HANDOVER

**Target Repository:** `https://github.com/health-tribe/htt-flutter.git` (`local-testing`, currently read-only on Mac at `e0ccb6138f527ae1b7205e16407254b52532fd8e`)  
**Note:** Windows team owns all canonical backend edits, PostgreSQL migrations, Cognito claim wiring, and Shopify connector stabilization. Mac Stage 1 made **zero edits** to `canonical_repositories/backend`.

## 1. Priority Cutover Checklist (MW-01 through MW-10)
1. **MW-01 — Customer Support Mount & PG 17 Schema:** Apply `canonical_integration_kit` 52-table `support.*` schema and mount `customer_support/` (189 operations) under `/api/v1/support/*` and `/api/v1/support-admin/*` (with P0 safety priority/escalation consistency matching SLA policy).
2. **MW-02 — Cognito Auth & Admin RBAC Claims:** Wire Cognito/JWT role claims (`SUPPORT_OPS_ADMIN`, `SUPPORT_FINANCE_ADMIN`, `SUPPORT_CARE_AGENT`, `SUPPORT_PARTNER_ADMIN`, `SUPPORT_AUDITOR`, `SUPER_ADMIN`) + server-enforced `partner_id` scopes (zero trust in `X-Actor-*` headers in prod).
3. **MW-03 — Authoritative Entity Ownership Checks:** Validate ownership server-side for every client-supplied context ID (`order_id`, `order_line_id`, `product_id`, `sku_id`, `brand_id`, `partner_id`, `payment_id`, `wallet_ref`, `challenge_id`, `run_session_id`, `ticket_id`). Reject cross-customer / cross-partner access with `403`.
4. **MW-04 — Wallet Denomination Correction:** Update `services/wallet_service.py:19` `DEFAULT_SILVER_PER_GOLD` from `100` to **`1000`** (`1 Gold = 1,000 Silver = INR 1`), while preserving historical ledger rows/versions.
5. **MW-05 — Feature Flags (Baseline Delivered):** `GET /api/config/features` (`routers/sessions.py` at `e0ccb61`) already serves `DISCOVER_*` flags defaulting `False`. Next stage will extend `/api/config/widgets` & `/api/config/mobile-engagement`.
6. **MW-06 — Shopify Connector & Attribution Preservation:** Complete delivery of `connector` package imported by `routers/commerce_shopify.py`, preserving API version `2026-10` and webhook secret hardening (`APP_SHARED_SECRET` + `PER_SHOP_SECRETS`).
7. **MW-07 — Push Token Unregister & Reassignment:** Reassign existing device tokens in `ap_push_tokens` when a different `user_id` logs in on the same device, and expose `DELETE /api/push/unregister` for logout / account deletion.
8. **MW-08 — Notification Table Consolidation:** Merge `ap_notifications` and `public.notifications` queries in `GET /api/users-v2/notifications` and `GET /api/notifications/` (`routers/users.py` & `notifications.py`); upgrade `POST /api/admin/notifications/broadcast` to dispatch push + require Maker-Checker.
9. **MW-09 — Erasure Hold & Run Chunked GPS:** Check active Support disputes / financial holds during account deletion erasure; implement `/api/v1/runs/chunks` for runs exceeding 20k GPS points and Admin Run moderation APIs.
10. **MW-10 — KliK/YAP Server Persistence & Reminder Preferences:** Expose authenticated endpoints for saved meals, KliK dietary preferences, personalization opt-outs (`Not today`, `Don't suggest again`), 7-day meal plan versions, and meal/challenge reminder preferences (`/api/users-v2/reminder-preferences`).

## 2. Support Safety & Financial Policy Constraints
- **Callback Windows:** Preserve `09:00–12:00`, `12:00–15:00`, and `15:00–18:00` IST windows.
- **Safety Consistency:** When a safety escalation qualifies as P0, server ticket priority, SLA policy, dashboard summary counts, and engagement suppression must stay mutually consistent.
- **Maker-Checker:** Financial refunds/wallet credits require two distinct authorized actors plus `expected_payload_hash` verification.
