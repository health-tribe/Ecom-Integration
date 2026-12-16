# Customer Support & Resolution Module — External Dependency & Decision Backlog

All items below live outside the `shopify/` standalone connector or require product/architecture sign-off. Unavailable canonical interfaces **must fail closed** with isolated test adapters until supplied.

---

## 1. Canonical Backend & Infrastructure Dependencies

| ID | Dependency | Owner | Blocking Phase | Fail-Closed Behavior |
|---|---|---|---|---|
| **DEP-01** | Canonical PostgreSQL schema & PK/FK data types (`users`/`customers`, `partners`, `orders`, `order_lines`, `payments`, `skus`, `warehouses`) | Health Tribe Backend | Phase 1A (Migrations) | Keep PG migrations unapplied; run SQLite reference repo in standalone tests. |
| **DEP-02** | `CustomerIdentityProvider` (JWT/session auth, `session_epoch`, entity ownership check, `UNVERIFIED_INTAKE` OTP/verification rule) | Health Tribe Auth | Phase 1A / 4A | Return `401`/`503` on customer routes; never disclose foreign records. |
| **DEP-03** | Canonical `OrderContextProvider` & `FulfilmentUnitResolver` production implementations (parent checkout -> partner sub-orders, historical line partner attribution, promised delivery dates) | Health Tribe Commerce | Phase 2A (Standalone bridge implemented via structural ports; canonical backend wiring PG/Staging 5C) | Block order-linked creation/reads (`503`); `GET /customer/bootstrap` degrades to unlinked help (`order_context_available=false` unless `require_live_orders=true`). |
| **DEP-04** | `PaymentFinancialBridge` & `SupportApprovalBridge` (authoritative remaining refundable amount, real customer refund execution, partner settlement adjustment, `ApprovedAction` issuance) | Health Tribe Finance / Backend | Phase 3A (Read/inspect fails closed cleanly in Phase 2A) | Never execute financial mutations or issue `OrderService.action` without canonical approval (`503`). |
| **DEP-05** | `RewardsWalletBridge` (reward tx lookup, challenge progress, idempotent wallet adjustment) | Health Tribe Rewards | Phase 2A (Standalone fail-closed/test ref ready) / Phase 3A (credit mutation) | Fail closed (`503`) on reward/challenge lookups; zero direct wallet writes. |
| **DEP-06** | `DiagnosticsContextBridge` & `DeviceContextBridge` (booking/report metadata, device pairing/warranty context) | Health Tribe Diagnostics / IoT | Phase 2A (Standalone fail-closed/test ref ready; prod wiring 5C) | Fail closed (`503`); block `CLINICAL_RESTRICTED` evidence without `COMPLIANCE_OFFICER`/`SUPER_ADMIN`. |
| **DEP-07** | `EvidenceStorageProvider` (private S3 bucket, pre-signed PUT/GET URLs, malware scanner webhook/status) | Platform / Infra | Phase 3B | Reject uploads/downloads (`503`); quarantine stays enforced. |
| **DEP-08** | `NotificationDeliveryProvider` (Email, SMS, WhatsApp, Push, Partner email links) | Platform / Comms | Phase 3C | Outbox & `notification_deliveries` remain `PENDING`/retryable; ticket state unaffected. |
| **DEP-09** | Canonical `admin_dependency`, `assignee_validator`, `validate_actor_role`, and `PartnerRegistryProvider` implementations + production `PartnerRepository` / `MasterData` | Health Tribe Backend | Phase 1A / 1B / 5C | `deny_access` (`401`) by default; `ASSIGN`/participant role checks return `403` fail-closed without canonical verification; partner profile/subcase returns `503` without canonical `PartnerRegistryProvider`. *(No cross-partner override mechanism implemented in Phase 1B; explicit approved RBAC required if ever needed.)* |
| **DEP-10** | Live Shopify `2026-10` dummy-store E2E & independent merchant OAuth verification (`shopify/` pending items) | Integration Team | Phase 5C | Keep `allow_test_writes=False`, `test_mode=True`, and `HT-TEST-` guards active. |
| **DEP-11** | `UNIWARE` adapter implementation (currently declared in `SUPPORTED_PROVIDERS` only) | Integration Team | Future / Multi-provider | `IntegrationRouter` / `Phase2AService` raises `Conflict("Provider unavailable")`. |
| **DEP-12** | Existing Health Tribe Web Admin frontend repository, design system, auth provider, and routing shell | Health Tribe Frontend | Phase 5A | Block Web Admin UI coding until repo access is granted; backend operational, config & conversational admin APIs (`ADM-01`–`ADM-22`) complete first (`Phases 1A–4C`). |
| **DEP-13** | Existing Health Tribe Flutter application repo, Figma screens (`F01`–`F27`), Riverpod/auth shell & Android/iOS SDK matrix for Google ML Kit compatibility check | Health Tribe Mobile | Phase 5B | Do **not** install ML Kit or begin Flutter implementation during backend phases; core flows must never depend on ML Kit availability. |

---

## 2. Product, Policy & Governance Decisions Required

| ID | Unresolved Decision | V4.0 Ref | Impacted Modules |
|---|---|---|---|
| **DEC-01** | Confirm 37 enumerated tables vs V4.0's "38" label, and decide whether `notification_*` and `jobs` reuse existing Health Tribe backend tables or live in `support` schema. | §5, §28 | `SUPPORT_DATABASE_DESIGN.md` |
| **DEC-02** | Approve commercial thresholds: auto-refund caps, maker-checker amount/role matrix, goodwill wallet credit caps, replacement rules, and partial refund/restock rules (`ShopifyAfterSales` currently hardcodes `NO_RESTOCK` & `DEFECTIVE`). | §10, §31, §38 | `resolution_policies`, `action_approvals` |
| **DEC-03** | Approve commercial/operational SLA targets per priority (`P0`–`P4`), partner acknowledgement targets, regional `business_calendars` hours & holidays, `WAITING_CUSTOMER` pause rules, and auto-close inactivity window (`Phase 2B` engine implemented; Linux target images must also ensure OS `/usr/share/zoneinfo` or PyPI `tzdata` for Python 3.9 `zoneinfo`). | §11, §30, §38 | `sla_policies`, `business_calendars` |
| **DEC-04** | Decide whether `CUSTOMER_CARE` may act on `TRACKING_UPDATE_FAILED` in `shopify/connector/admin_api.py`, or strictly via linked `support.tickets` / `support.partner_cases`. | `admin_api.py`, `incidents.py` | `SUPPORT_RBAC_MATRIX.md` |
| **DEC-05** | Define unverified intake (`INT-02`) rules: OTP verification prior to ticket creation vs restricted unverified intake row. | §33 (`INT-02`) | `tickets`, `/customer/intake/unverified` |
| **DEC-06** | Approve DPDP data retention periods, legal hold criteria for account deletion with open disputes, evidence size/MIME limits, and clinical evidence access roles. | §35, §38, §39.9 | `ticket_attachments`, `audit_log` |
| **DEC-07** | Confirm existing Figma navigation & dynamic form field schemas per L1/L2 category for Flutter `F01`–`F27`. | §39.11 | Flutter & `ticket_categories.form_schema` |
| **DEC-08** | Approve AI inference scope, model hosting (CPU ONNX vs external), and PII scrubbing policy for **post-release Deferred Phase 4B**. | §15, §18, Addendum §I | `intelligence/` *(Deferred Post-Release)* |
| **DEC-09** | Approve deterministic English / Hindi / Hinglish intent phrase dictionaries, localized IN_APP_CHAT response templates, allowlisted Intent-to-API handler mappings (`Phase 2B §11`), and user-consent / on-device privacy disclosure for optional ML Kit preprocessing (`invoice OCR` / `translation`). | Addendum §C, §G, Phase 2B §11 | `chat_intent_rules`, `notification_templates`, Flutter Phase 5B |
| **DEC-10** | Explicit authorization gate confirming zero LLM, embedding, vector DB, AI agent, AI response generation, or GPU dependencies exist prior to separate post-release Phase 4B approval. | Addendum §I | All `customer_support/` Phases `1A`–`5C` |
