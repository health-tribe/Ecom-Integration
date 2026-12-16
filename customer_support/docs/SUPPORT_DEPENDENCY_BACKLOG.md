# Customer Support & Resolution Module — External Dependency & Decision Backlog

All items below live outside the `shopify/` standalone connector or require product/architecture sign-off. Unavailable canonical interfaces **must fail closed** with isolated test adapters until supplied.

---

## 1. Canonical Backend & Infrastructure Dependencies

| ID | Dependency | Owner | Blocking Phase | Fail-Closed Behavior |
|---|---|---|---|---|
| **DEP-01** | Canonical PostgreSQL schema & PK/FK data types (`users`/`customers`, `partners`, `orders`, `order_lines`, `payments`, `skus`, `warehouses`) | Health Tribe Backend | Phase 1A (Migrations) | Keep PG migrations unapplied; run SQLite reference repo in standalone tests. |
| **DEP-02** | `CustomerIdentityProvider` (JWT/session auth, `session_epoch`, entity ownership check, `UNVERIFIED_INTAKE` OTP/verification rule) | Health Tribe Auth | Phase 1A / 4A | Return `401`/`503` on customer routes; never disclose foreign records. |
| **DEP-03** | `OrderContextProvider` & `FulfilmentUnitResolver` (parent checkout -> partner sub-orders, historical line partner attribution, promised delivery dates) | Health Tribe Commerce | Phase 2A | Block order-linked creation/reads (`503`); orderless tickets still permitted. |
| **DEP-04** | `PaymentFinancialBridge` & `SupportApprovalBridge` (authoritative remaining refundable amount, real customer refund execution, partner settlement adjustment, `ApprovedAction` issuance) | Health Tribe Finance / Backend | Phase 3A | Never execute financial mutations or issue `OrderService.action` without canonical approval (`503`). |
| **DEP-05** | `RewardsWalletBridge` (reward tx lookup, challenge progress, idempotent wallet adjustment) | Health Tribe Rewards | Phase 2A / 3A | Fail closed (`503`) on reward/challenge lookups; zero direct wallet writes. |
| **DEP-06** | `DiagnosticsContextBridge` & `DeviceContextBridge` (booking/report metadata, device pairing/warranty context) | Health Tribe Diagnostics / IoT | Phase 2A | Fail closed (`503`); block `CLINICAL_RESTRICTED` evidence without authorized role. |
| **DEP-07** | `EvidenceStorageProvider` (private S3 bucket, pre-signed PUT/GET URLs, malware scanner webhook/status) | Platform / Infra | Phase 3B | Reject uploads/downloads (`503`); quarantine stays enforced. |
| **DEP-08** | `NotificationDeliveryProvider` (Email, SMS, WhatsApp, Push, Partner email links) | Platform / Comms | Phase 3C | Outbox & `notification_deliveries` remain `PENDING`/retryable; ticket state unaffected. |
| **DEP-09** | Canonical `admin_dependency`, `assignee_validator`, and `PartnerRegistryProvider` implementations + production `PartnerRepository` / `MasterData` | Health Tribe Backend | Phase 1A / 1B / 5B | `deny_access` (`401`) by default; `ASSIGN`/member validation returns `403` without `assignee_validator`; partner profile/subcase returns `503` without canonical `PartnerRegistryProvider`. |
| **DEP-10** | Live Shopify `2026-10` dummy-store E2E & independent merchant OAuth verification (`shopify/` pending items) | Integration Team | Phase 5B | Keep `allow_test_writes=False`, `test_mode=True`, and `HT-TEST-` guards active. |
| **DEP-11** | `UNIWARE` adapter implementation (currently declared in `SUPPORTED_PROVIDERS` only) | Integration Team | Future / Multi-provider | `IntegrationRouter` / `Phase2AService` raises `Conflict("Provider unavailable")`. |

---

## 2. Product, Policy & Governance Decisions Required

| ID | Unresolved Decision | V4.0 Ref | Impacted Modules |
|---|---|---|---|
| **DEC-01** | Confirm 37 enumerated tables vs V4.0's "38" label, and decide whether `notification_*` and `jobs` reuse existing Health Tribe backend tables or live in `support` schema. | §5, §28 | `SUPPORT_DATABASE_DESIGN.md` |
| **DEC-02** | Approve commercial thresholds: auto-refund caps, maker-checker amount/role matrix, goodwill wallet credit caps, replacement rules, and partial refund/restock rules (`ShopifyAfterSales` currently hardcodes `NO_RESTOCK` & `DEFECTIVE`). | §10, §31, §38 | `resolution_policies`, `action_approvals` |
| **DEC-03** | Approve SLA targets per priority (`P0`–`P4`), partner acknowledgement targets, `Asia/Kolkata` business hours & holidays, `WAITING_CUSTOMER` pause rules, and auto-close inactivity window. | §11, §30, §38 | `sla_policies`, `business_calendars` |
| **DEC-04** | Decide whether `CUSTOMER_CARE` may act on `TRACKING_UPDATE_FAILED` in `shopify/connector/admin_api.py`, or strictly via linked `support.tickets` / `support.partner_cases`. | `admin_api.py`, `incidents.py` | `SUPPORT_RBAC_MATRIX.md` |
| **DEC-05** | Define unverified intake (`INT-02`) rules: OTP verification prior to ticket creation vs restricted unverified intake row. | §33 (`INT-02`) | `tickets`, `/customer/intake/unverified` |
| **DEC-06** | Approve DPDP data retention periods, legal hold criteria for account deletion with open disputes, evidence size/MIME limits, and clinical evidence access roles. | §35, §38, §39.9 | `ticket_attachments`, `audit_log` |
| **DEC-07** | Confirm existing Figma navigation & dynamic form field schemas per L1/L2 category for Flutter `F01`–`F27`. | §39.11 | Flutter & `ticket_categories.form_schema` |
| **DEC-08** | Approve AI inference scope, model hosting (CPU ONNX vs external), and PII scrubbing policy for Phase 4B. | §15, §18 | `intelligence/` |
