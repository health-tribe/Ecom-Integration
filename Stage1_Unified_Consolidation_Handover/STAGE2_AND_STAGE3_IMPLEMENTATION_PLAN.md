# Stage 2 and Stage 3 Implementation Plan

## Scope & Sequencing Principles
- **Stage 1 Baseline (Complete locally on Mac):**
  - Canonical Flutter consolidation branch: `integrate/healthtribe-unified-stage1` (`874f2e8`)
  - Canonical Web Admin consolidation branch: `integrate/healthtribe-admin-stage1` (`6e75ea3`)
  - Read-only Canonical Backend reference branch: `local-testing` (`e0ccb6138f527ae1b7205e16407254b52532fd8e`)
- Stage 2 covers **Canonical Windows Backend Integration & Hardening** (no production cutover without verification).
- Stage 3 covers **Dynamic Configuration, Orchestrated Engagement & Approved UI/Widget Extensions**.
- **Strict Boundaries Preserved Throughout:** No official running rewards enabled, no unapproved Figma/Flutter redesigns, no AWS/staging/prod mutations without founder sign-off, and no promotion of QA fixtures/bypasses into production routes.

---

## Stage 2 — Canonical Windows Backend & Auth Cutover

### 2.1 Customer Support 52-Table PostgreSQL & API Mount
- Apply PostgreSQL schema and bind canonical repositories for all Customer Support tables (`tickets`, `ticket_messages`, `ticket_events`, `callbacks`, `support_config`, `partner_cases`, `financial_cases`, `audit_logs`, etc.) instead of macOS SQLite QA stores.
- Mount the full Customer Support API surface and Web Admin Support routes under the canonical FastAPI prefix in `htt-flutter` (`local-testing` / active Windows branch).
- Reconcile any contract deltas documented in `CURRENT_AND_PROPOSED_API_REGISTRY.json` and `CANONICAL_BACKEND_DEPENDENCIES.md`.

### 2.2 Cognito Auth, RBAC & Server-Authoritative Isolation
- Replace QA bearer-token shims with Cognito JWT validation + role/partner claims (`super_admin`, `ops_admin`, `care_agent`, `finance_admin`, `partner_viewer`).
- Enforce server-side ownership checks across every Flutter-supplied contextual identifier (`order_id`, `order_line_id`, `product_id`, `sku_id`, `brand_id`, `partner_id`, `payment_id`, `challenge_id`, `run_session_id`, `ticket_id`, `meal_plan_id`).
- Enforce dual-control Maker-Checker approval in transactional DB workflows so the requester (`created_by`) cannot approve/settle their own financial case.

### 2.3 Shopify, Order/Payment & Wallet 1000:1 Reconciliation
- Complete Windows Shopify connector integration while preserving Shopify API version and idempotent webhook contracts.
- Correct any fallback wallet denomination paths to **1 Gold = 1,000 Silver = INR 1** for new operations while preserving historical ledger rows/currency versions cleanly.
- Implement authoritative order-line lookup and multi-order disambiguation APIs matching Flutter Customer Care contracts.

### 2.4 Push-Token Privacy, Notification Inbox & Cross-Device State
- Implement authenticated push-token unregister/rebind endpoint on logout and account switch so stale OneSignal/FCM tokens never leak notifications across accounts sharing a device.
- Provide canonical Notification Inbox API, cross-device read/dismiss reconciliation, and server-side reminder preference persistence (`GET/PUT /api/notifications/preferences`).
- Implement `account deletion erasure hold` integration with open Customer Care/safety/financial tickets.

### 2.5 KliK/YAP, Long-Duration Run Upload & Shared State APIs
- Implement canonical KliK/YAP endpoints:
  - Saved meals CRUD (`account_id` derived from verified Cognito identity, never client-supplied).
  - User dietary/exclusion preferences sync.
  - Versioned interactive 7-day meal plans with optimistic concurrency / version checks and idempotent submission IDs.
  - Historical nutrition trends (supporting true multi-day vs single-day summary distinction).
- Implement chunked GPS point upload + checksum verification for long outdoor runs exceeding 20,000 coordinates.
- Implement server-side Engagement suppression lookup tied to active urgent safety/open complaint tickets.

### 2.6 Stage 2 Exit Gate
- Full Postgres + Cognito staging verification.
- Physical iPhone UAT executed by founder (`IPHONE_UAT_RUNBOOK.md`) against integrated staging/QA environment (`PENDING_FOUNDER_APPROVAL` before production promotion).

---

## Stage 3 — Dynamic Admin Configuration, Shared State/Time & Approved Engagement

### 3.1 Dynamic Web Admin Configuration Remediation
- Replace hardcoded/read-only Admin config controls listed in `ADMIN_CONFIGURATION_REMEDIATION_MATRIX.csv` with backend-persisted, audit-logged configuration endpoints:
  - Feature flags & kill switches (with real-time/TTL propagation and audit trail).
  - Dynamic SLA policy thresholds & priority escalation rules (preserving approved safety defaults).
  - Callback IST slot capacities & holiday/blackout windows.
  - Dynamic Care Intelligence taxonomy/keyword boosts without app redeployment.

### 3.2 Unified Shared State, Shared Space & Time State Orchestration
- Implement unified versioned cross-domain state envelopes across Identity, Nutrition, Running, Steps, Challenges, Wallet, Membership, Orders, Customer Care, and Notification Preferences (`SHARED_STATE_SPACE_TIME_ARCHITECTURE.md`).
- Standardize IANA timezone + explicit `utc_offset_minutes` headers/payloads across Flutter and Backend for midnight rollovers, day-streak evaluation, IST callback windows (`09:00–12:00`, `12:00–15:00`, `15:00–18:00 IST`), and DST/travel edge cases.

### 3.3 Platform-Compatible Widget & Engagement Architecture (Pending Approval)
- **Requires explicit founder approval (`PENDING_FOUNDER_APPROVAL`):**
  - Hourly/time-window widget timeline scheduling (WidgetKit timeline policies on iOS & `WorkManager`/alarm batching on Android without aggressive background polling).
  - Optional ActivityKit Live Activities (iOS) / Android foreground workout notification expansion, if prioritized.
  - Graduated engagement nudges and adaptive frequency policies once complaint-suppression telemetry is proven in Stage 2.

### 3.4 Remediation of Pre-Existing Unrelated Baseline Issues
- Track and resolve pre-existing out-of-scope baseline items separately (e.g., `running_meal_widget_w2_test.dart` macOS pixel golden variance, non-Customer-Care pre-existing Flutter/Admin lints if any emerge outside strict scopes).
