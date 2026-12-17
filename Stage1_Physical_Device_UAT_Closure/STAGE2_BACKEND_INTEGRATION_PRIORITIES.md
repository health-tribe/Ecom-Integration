# Stage 2 Backend Integration Priorities & Next Handover Notes

## 1. Core Canonical Backend Blockers (Windows Team Ownership)
1. **Mount `customer_support/` (189 operations, 52 PostgreSQL tables):** Bind `SQLite` reference abstractions to PostgreSQL 17 repositories and mount under `/api/v1/support/*` with Cognito JWT RBAC (`super_admin`, `ops_admin`, `care_agent`, `finance_admin`, `partner_viewer`) + Maker-Checker DB enforcement.
2. **Shopify Connector (`connector/`) & Authoritative Entity Ownership:** Resolve `NO_CONNECTOR_DIR` on `htt-flutter`, enforce server-verified ownership for `order_id`, `order_line_id`, `product_id`, `sku_id`, `brand_id`, `partner_id`, `payment_id`, `challenge_id`, and `ticket_id`.
3. **Wallet Denomination Correction:** Update `services/wallet_service.py` fallback (`DEFAULT_SILVER_PER_GOLD`) from `100` to **`1000`** (`1 Gold = 1,000 Silver = INR 1`) while preserving historical ledger rows.
4. **Push Token Unregister / Reassignment & Dual-Inbox Merge:** Deploy `POST /api/push/register` account reassignment + `DELETE /api/push/unregister` on logout, unify `ap_notifications` + `notifications` inbox, and honor deletion erasure holds for open safety/financial tickets.
5. **KliK / YAP & Long-Run Chunked Upload APIs:** Canonical endpoints for Saved Meals CRUD (account derived strictly from Cognito `sub`), Dietary Preferences, Versioned 7-day Meal Plans with optimistic concurrency & idempotent submission IDs, and chunked GPS coordinate ingestion (>20,000 points).

## 2. Next-Handover UX & Feature Extensions (From Physical Device Session)
- **KliK Floating Dock (`_KlikFloatingActionDock`, `1a37ee2`):**
  - **Run (Live):** Preserved as floating pill above bottom nav bar (`Your Insights` default landing; `Insights` return pill in Run).
  - **Trek (Next Feature):** Build dedicated outdoor Trek tracker + elevation profile + offline trail checkpoints when prioritized after Stage 1 sign-off.
  - **Ping (Next Feature — Stage 2/3 Buddy Nudge):** Add backend `/api/social/ping` (rate-limited, opt-in friend visibility, quiet-hours + complaint suppression aware, OneSignal targeted delivery) replacing the Stage 1 local preview sheet.
- **Stage 3 Coordination Note:** Coordinate cleanly with Stage 3 Agent 4 (`HealthTribe_Stage3_Dynamic_Configuration_Implementation_Review.zip`) only after Stage 2 canonical backend routes stabilize.
