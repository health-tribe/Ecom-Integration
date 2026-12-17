# Customer Support & Resolution Module — Reconciled API Registry

**Status:** Final Frozen Engineering Standalone Backend Registry (**`189` implemented HTTP operations across `162` OpenAPI Support paths** spanning Phases `1A`–`4A`, `4C`, Stage 1 Alignment, Hardening, Group 16 Human Channels & Centralized Callback Operations `CS19`–`CS23`, Final Engineering Closures, and Group 17 Admin Ops Extensions + Hardened Exports; `0` duplicate routes). Phase `4B` (`POST /admin/tickets/{ticket_id}/ai/assist`) remains **DEFERRED POST-RELEASE**.  
**Existing Connector APIs (Preserved Untouched):** `51` HTTP endpoints (`49` admin routes under `/api/v1/integration` + `2` webhook routes under `/health` & `/webhooks/shopify`).  
**Support Base Prefix:** `/api/v1/support` (**`189` implemented initial-release HTTP operations across `162` OpenAPI Support paths**, plus `1` deferred post-release Phase 4B AI endpoint [`POST /admin/tickets/{ticket_id}/ai/assist`] = `190` total catalogued endpoints; Group 16 Human Channels & Callbacks `/customer/callbacks*`, `/customer/human-channels`, `/customer/live-agent-chat/sessions`, `/admin/callbacks*`, `/admin/human-channels*` remain **strictly separate** from `/internal/notifications/callbacks`; `/customer/intake/unverified` remains proposed/deferred pending `DEC-05`).

---

## 1. API Group Summary (V4.0 Section 16 Reconciliation)

| # | V4.0 API Group | Planned Count | Route Base | Primary Principal |
|---|---|---|---|---|
| 1 | Customer ticket APIs | 10 | `/api/v1/support/customer` | `CustomerPrincipal` (or `UNVERIFIED_INTAKE` for restricted intake) |
| 2 | Communication and evidence | 5 | `/api/v1/support/tickets/{ticket_id}` & `/customer/tickets/{ticket_id}` | `CustomerPrincipal` / Agent / Partner (audience-scoped) |
| 3 | Admin ticket operations | 18 (+1 deferred 4B AI) | `/api/v1/support/admin/tickets` | Agent / Supervisor / Ops / Finance / Tech / Compliance / Super (`17` impl in Group 3 + `bulk-assign` proposed; `ai/assist` deferred to Phase 4B; partner subcases view in Group 5) |
| 4 | Queue and agent management | 9 | `/api/v1/support/admin/queues`, `/agents` | Supervisor / Ops / Super (`9` impl, `0` proposed) |
| 5 | Partner support | 14 | `/api/v1/support/partners/{partner_id}/cases`, `/admin/tickets/{ticket_id}/partner-cases` | `PartnerPrincipal` (`13` impl incl. `/slas` & `/admin/tickets/{id}/partner-cases` + `1` proposed `/tracking`) |
| 6 | Category and routing configuration | 10 | `/api/v1/support/admin/categories`, `/routing-rules` | Ops / Tech / Super (`10` impl, `0` proposed) |
| 7 | SLA and escalation configuration | 12 | `/api/v1/support/admin/sla-policies`, `/calendars`, `/escalation-rules`, `/sla/instances`, `/tickets/{id}/slas` | Ops / Tech / Compliance / Super / Agent+ read (`12` impl, `0` proposed; `+1` partner `/slas` in Group 5 = `13` total Phase 2B routes) |
| 8 | Resolution and approval | 10 | `/api/v1/support/admin/resolutions`, `/policies` | Agent / Supervisor / Ops / Finance / Compliance / Super |
| 9 | Automation configuration | 8 | `/api/v1/support/admin/automation` | Ops / Tech / Compliance / Super (`8` impl in Phase 2C, `0` proposed; `kill-switch` supports per-rule ID and `global`) |
| 10 | Internal event integration | 5 | `/api/v1/support/internal` | `INTERNAL_SERVICE` (mTLS / service auth) & Tech/Super (`5` impl in Phase 2C, `0` proposed; `/reconciliation/trigger` runs durable SLA lifecycle recovery while deferring financial action reconciliation to Phase 3A) |
| 11 | Knowledge base | 6 | `/api/v1/support/kb`, `/admin/kb` | Customer / Agent / Partner (approved only) & Admin |
| 12 | Reports and dashboard | 8 | `/api/v1/support/admin/reports`, `/dashboard` | Agent / Supervisor / Ops / Finance / Tech / Compliance / Super |
| 13 | Audit and feedback | 5 | `/api/v1/support/admin/audit`, `/customer/tickets/{ticket_id}/feedback` | Customer (feedback) & Supervisor / Compliance / Super (audit) |
| 14–15 | Deterministic conversational support (`Phase 4C`) | 18 | `/api/v1/support/customer/chat`, `/admin/chat` | `CustomerPrincipal` (owner) & Ops / Tech / Compliance / Super / Agent (`18` impl: `8` customer + `10` admin; superseded proposed 15-route draft in Section 4) |
| 16 | Human support channels & callbacks (`CS19`–`CS23`) | 17 | `/api/v1/support/customer/human-channels`, `/customer/callbacks`, `/customer/live-agent-chat/sessions`, `/admin/human-channels`, `/admin/callbacks*` | `CustomerPrincipal` (verified `contact_ref` owner) & Care / Supervisor / Ops / Super (`17` impl across `16` paths) |
| 17 | Admin ops extensions, closures & hardened exports | 25 | `/api/v1/support/admin/dashboard/intelligence`, `/admin/buckets`, `/admin/tickets/search`, `/admin/tickets/bulk-operations`, `/admin/views`, `/admin/reports/*`, `/admin/exports*`, `/customer/suppression-summary`, `/customer/contact-references`, `/admin/customers/{id}/erasure-hold`, `/tickets/{id}/attachments` | Agent+ / Ops / Compliance / Partner-scoped & Customer (`21` Group 17 Admin Ops across `19` paths + `4` Final Engineering Closures = `25` impl) |
| **Initial Release (Groups 1–17 *(excl. 4B AI)***) | **Implemented OpenAPI Operations (`1A–4C` + Group 16 + Closures + Group 17)** | **189 impl (+ unimplemented proposed specs)** | `/api/v1/support/...` | **`189` implemented (`1A–4C` + Group 16 + Final Closures + Group 17 across `162` OpenAPI paths); zero duplicate paths; `/customer/intake/unverified` & partner `/tracking` remain proposed/deferred** |
| **Deferred Post-Release (`4B`)** | `POST /admin/tickets/{ticket_id}/ai/assist` | **1** | `/api/v1/support/admin/tickets/{id}/ai/assist` | **Excluded from initial release (`Phase 4B`)** |
| **Grand Total Catalogued** | **Implemented + Deferred `4B`** | **190** | `/api/v1/support/...` | **`189` implemented initial-release (`162` Support OpenAPI paths); `1` deferred post-release (`4B`)** |

---

## 2. Detailed Endpoint Contracts

### Group 1: Customer Ticket APIs (10 Endpoints — `/api/v1/support/customer`)
All require `CustomerPrincipal` (`401` if unauthenticated) except restricted `/intake/unverified` (`INT-02`), and set `Cache-Control: no-store`.

| Method | Path | Purpose | Key Guards / Idempotency | Errors |
|---|---|---|---|---|
| `GET` | `/customer/bootstrap` | Return `F01` context: recent orders summary, active ticket count, allowed L1 categories | Ownership scoped to `customer_id` | 401, 503 |
| `GET` | `/customer/contexts` | List selectable customer entities (orders, payments, rewards, bookings, devices) for `F02` | Filtered by `entity_type`; never leaks other accounts | 401, 503 |
| `GET` | `/customer/categories` | Dynamic category tree, form fields, evidence policy & `policy_version_id` (`F03`/`F05`) | Active categories only | 401 |
| `POST` | `/customer/self-service/check` | Live authoritative self-service lookup (tracking, refund status, duplicate active ticket `F04`/`F09`) | Verifies `entity_id` ownership (`INT-01`) | 401, 403, 404, 503 |
| `POST` | `/customer/tickets` | Idempotent ticket creation (`F07`->`F08`); order optional | `Idempotency-Key` + `request_payload_hash` (`INT-03`); `409` on changed payload | 400, 401, 403, 409, 422, 503 |
| `POST` | `/customer/intake/unverified` | Restricted email/phone intake (`INT-02`) | Rate-limited; returns generic ref only; zero entity disclosure | 400, 422, 429 |
| `GET` | `/customer/tickets` | Paginated list of customer's tickets (`F10`) | Strictly `customer_id == principal.customer_id` | 401, 422 |
| `GET` | `/customer/tickets/{ticket_id}` | Customer-safe ticket projection, timeline, resolution status (`F11`, `F13`, `F14`, `F25`) | `customer_id` match (`404` if foreign); strips `INTERNAL_ONLY` | 401, 404 |
| `POST` | `/customer/tickets/{ticket_id}/dispute` | Confirm or dispute resolution / reopen eligible ticket (`F15`, `F25`) | `row_version` CAS; policy reopen eligibility check | 401, 404, 409, 422 |
| `POST` | `/customer/tickets/{ticket_id}/cancel-request` | Submit customer-requested line cancellation (`F16`) | Creates proposed resolution/checks live order eligibility | 401, 404, 409, 422, 503 |

### Group 2: Communication & Evidence (5 Endpoints)
| Method | Path | Auth | Purpose & Guards | Errors |
|---|---|---|---|---|
| `GET` | `/tickets/{ticket_id}/messages` | Customer / Agent / Partner | Returns visibility-filtered thread (`CUSTOMER_PUBLIC` for customer; `PARTNER_SHARED` for partner; all for authorized agent) | 401, 403, 404 |
| `POST` | `/tickets/{ticket_id}/messages` | Customer / Agent / Partner | Idempotent reply via `client_message_id`; resumes `WAITING_CUSTOMER` / `WAITING_PARTNER` | 401, 403, 404, 409, 422 |
| `POST` | `/tickets/{ticket_id}/attachments/upload-url` | Customer / Agent / Partner | Issues pre-signed upload URL (`SEC-03`); validates MIME, max size, `sha256`; creates `QUARANTINED` row | 401, 403, 404, 413, 422, 503 |
| `POST` | `/tickets/{ticket_id}/attachments/{attachment_id}/confirm` | Customer / Agent / Partner | Marks upload complete; triggers malware scan job | 401, 403, 404, 409 |
| `GET` | `/tickets/{ticket_id}/attachments/{attachment_id}/download-url` | Customer / Agent / Partner | Enforces `scan_status == 'CLEAN'`, visibility (`CLINICAL_RESTRICTED` gated), writes `audit_log`, 120s URL | 401, 403, 404, 409, 503 |

### Group 3: Admin Ticket Operations (12 Endpoints — `/api/v1/support/admin/tickets`)
| Method | Path | Roles | Purpose | Errors |
|---|---|---|---|---|
| `GET` | `/admin/tickets` | Agent+ | Search & filter (queue, priority, status, SLA state, partner, category, my queue) | 401, 403, 422 |
| `POST` | `/admin/tickets` | Agent+ | Agent-assisted / phone ticket creation (`Idempotency-Key`) | 401, 403, 409, 422 |
| `GET` | `/admin/tickets/{ticket_id}` | Agent+ | Full workspace: context links, partner cases, SLAs, actions, linked connector incident IDs | 401, 403, 404 |
| `POST` | `/admin/tickets/{ticket_id}/transition` | Agent+ (role-gated) | Validated state transition (`STA-01`) with `expected_row_version` | 401, 403, 404, 409, 422 |
| `POST` | `/admin/tickets/{ticket_id}/assign` | Agent (self-claim) / Supervisor+ | Claim/assign/reassign (`ticket_assignments` atomic active slot + capacity check) | 401, 403, 404, 409 |
| `POST` | `/admin/tickets/{ticket_id}/reclassify` | Agent+ | Update category/priority; logs `classification_results` override | 401, 403, 404, 409 |
| `POST` | `/admin/tickets/{ticket_id}/link-entity` | Agent+ | Attach order/payment/incident link (`ticket_entity_links`) | 401, 403, 404, 409 |
| `POST` | `/admin/tickets/{ticket_id}/relationships` | Supervisor+ / Agent | Link duplicate/parent/child/mass-incident ticket (`ticket_relationships`, cycle check) | 401, 403, 404, 409 |
| `POST` | `/admin/tickets/{ticket_id}/participants` | Supervisor+ | Add/revoke watcher/compliance participant (`ticket_participants`) | 401, 403, 404, 409 |
| `POST` | `/admin/tickets/bulk-assign` | Supervisor+ | Bounded batch assignment with per-ticket `row_version` result | 401, 403, 422 |
| `POST` | `/admin/tickets/{ticket_id}/ai/assist` | Agent+ | Optional PII-redacted summary / draft reply suggestion (read-only; graceful fallback if AI down) | 401, 403, 404, 503 |
| `GET` | `/admin/tickets/{ticket_id}/connector-context` | Agent+ (trail restricted to `Tech`/`Super`) | Live read via `OrderService.read` / `LifecycleProjection` / `IncidentManager` / `MonitoringService` | 401, 403, 404, 503 |

### Group 4: Queue & Agent Management (8 Endpoints — `/api/v1/support/admin`)
| Method | Path | Roles | Purpose |
|---|---|---|---|
| `GET` | `/admin/queues` | Agent+ | List queues and live open counts |
| `POST` | `/admin/queues` | Ops / Super | Create queue (`PLATFORM`/`PARTNER`/`FINANCE`/`OPS`/`COMPLIANCE`/`ENGINEERING`) |
| `PUT` | `/admin/queues/{queue_id}` | Ops / Super | Update queue active flag / fallback queue |
| `GET` | `/admin/queues/{queue_id}/members` | Supervisor+ | List queue members & skills |
| `POST` | `/admin/queues/{queue_id}/members` | Supervisor+ | Add/update agent membership & max concurrent |
| `DELETE` | `/admin/queues/{queue_id}/members/{agent_id}` | Supervisor+ | Deactivate agent from queue |
| `GET` | `/admin/agents/availability` | Supervisor+ | View agent online/busy/away state & capacity |
| `PUT` | `/admin/agents/me/availability` | Agent+ | Agent updates own shift/availability state |

### Group 5: Partner Support Portal & API (9 Endpoints — `/api/v1/support/partners/{partner_id}`)
Strict `partner_id in principal.partner_ids` and line-isolated `scope` on every endpoint (`SEC-02`).

| Method | Path | Roles | Purpose |
|---|---|---|---|
| `GET` | `/partners/{partner_id}/cases` | `PARTNER_ADMIN`, `PARTNER_AGENT`, Internal Ops+ | List partner-scoped cases (`partner_cases`) |
| `GET` | `/partners/{partner_id}/cases/{case_id}` | `PARTNER_*`, Internal Ops+ | Partner-safe case detail (isolated lines only; no health data) |
| `POST` | `/partners/{partner_id}/cases/{case_id}/acknowledge` | `PARTNER_*` | Acknowledge case (`acknowledged_at`, completes `PARTNER_ACK` SLA) |
| `POST` | `/partners/{partner_id}/cases/{case_id}/propose-resolution` | `PARTNER_*` | Propose refund/replacement/rejection with evidence (`row_version` CAS) |
| `POST` | `/partners/{partner_id}/cases/{case_id}/tracking` | `PARTNER_*` | Submit courier/AWB/POD update (`partner_case_history`) |
| `GET` | `/partners/{partner_id}/cases/{case_id}/history` | `PARTNER_*`, Internal Ops+ | View partner case action history |
| `GET` | `/partners/{partner_id}/profile` | `PARTNER_ADMIN`, Internal Ops+ | View partner support config (`partner_profiles`) |
| `PUT` | `/partners/{partner_id}/profile` | Internal Ops / Super | Configure partner portal mode, contact config, calendar |
| `GET` | `/partners/{partner_id}/cases/{case_id}/slas` | `PARTNER_*`, Internal Ops+ | View partner-isolated `PARTNER_ACK` / `PARTNER_RESPONSE` SLA instances & `sla_events` (`IMPLEMENTED 2B`) |
| `POST` | `/partners/{partner_id}/cases/{case_id}/messages` | `PARTNER_*` | Send `PARTNER_SHARED` message (`PARTNER_RESPONSE_RECEIVED` trigger) |

### Group 6: Category & Routing Configuration (8 Endpoints — `/api/v1/support/admin`)
| Method | Path | Roles | Purpose |
|---|---|---|---|
| `GET` | `/admin/categories` | Agent+ | List hierarchical category tree |
| `POST` | `/admin/categories` | Ops / Super | Create category (`level`, `safety_critical`, `form_schema`) |
| `PUT` | `/admin/categories/{category_id}` | Ops / Super | Update category / soft-deactivate (`active=false`) |
| `GET` | `/admin/routing-rules` | Supervisor+ | List versioned routing rules |
| `POST` | `/admin/routing-rules` | Ops / Tech / Super | Create `DRAFT` routing rule |
| `POST` | `/admin/routing-rules/{rule_id}/simulate` | Ops / Tech / Super | Dry-run rule priority & conditions against sample context (`ROU-02`) |
| `POST` | `/admin/routing-rules/{rule_id}/publish` | Ops / Super | Publish rule version immutably |
| `POST` | `/admin/routing-rules/{rule_id}/retire` | Ops / Super | Retire rule version |

### Group 7: SLA & Escalation Configuration (12 Admin Endpoints — `/api/v1/support/admin`, plus `1` Group 5 Partner Case SLA route = `13` Implemented in Phase 2B)
| Method | Path | Roles | Purpose |
|---|---|---|---|
| `GET` | `/admin/calendars` | Agent+ (read) | List business calendars (`timezone`, `working_hours`, `holidays`, `date_exceptions`, `continuous_clock`) |
| `POST` | `/admin/calendars` | Ops / Tech / Super | Create versioned business calendar (`UNIQUE(code, version)`) |
| `GET` | `/admin/sla-policies` | Agent+ (read) | List SLA policy versions (partner-scoped admins filtered safely) |
| `POST` | `/admin/sla-policies` | Ops / Tech / Super | Create draft SLA policy (`P0` requires `continuous_clock=true`, zero pauses) |
| `PUT` | `/admin/sla-policies/{policy_id}` | Ops / Tech / Super | Update draft SLA policy with `expected_row_version` CAS (`409` on published/retired/stale) |
| `POST` | `/admin/sla-policies/{policy_id}/publish` | Ops / Super | Publish immutable SLA policy version (`expected_row_version` CAS) |
| `POST` | `/admin/sla-policies/{policy_id}/retire` | Ops / Super | Retire SLA policy version without altering pinned open tickets (`expected_row_version` CAS) |
| `POST` | `/admin/sla-policies/simulate` | Agent+ (read) | Side-effect-free SLA deadline & warning simulation against configured business calendar |
| `GET` | `/admin/escalation-rules` | Agent+ (read) | List escalation rules (`level 1..3`, target queues, repeat intervals) |
| `POST` | `/admin/escalation-rules` | Ops / Tech / Super | Create escalation rule bound to SLA policy & target queue |
| `GET` | `/admin/tickets/{ticket_id}/slas` | Agent+ (scoped) | View master & partner-filtered SLA instances & immutable `sla_events` (`403` for customers) |
| `GET` | `/admin/sla/instances` | Supervisor / Ops / Compliance / Super | Filter `AT_RISK` / `BREACHED` / `RUNNING` / `PAUSED` / `COMPLETED` SLA instances (partner-isolated) |

### Group 8: Resolution & Approval (10 Endpoints — `/api/v1/support/admin`)
| Method | Path | Roles | Purpose |
|---|---|---|---|
| `GET` | `/admin/resolution-policies` | Agent+ | List resolution policies & immutable `policy_versions` |
| `POST` | `/admin/resolution-policies` | Finance / Ops / Super | Create resolution policy |
| `POST` | `/admin/resolution-policies/{policy_id}/versions` | Finance / Super | Publish new immutable `policy_versions` snapshot |
| `GET` | `/admin/tickets/{ticket_id}/actions` | Agent+ | List `resolution_actions` & `action_approvals` |
| `POST` | `/admin/tickets/{ticket_id}/actions` | Agent+ (policy-gated) | Propose resolution action (`command_key` idempotency, computes `payload_hash`) |
| `GET` | `/admin/approvals/pending` | Supervisor / Finance / Ops / Super | Maker-checker approval queue (excludes proposer's own actions) |
| `POST` | `/admin/actions/{action_id}/approve` | Supervisor / Finance / Ops / Super | Approve/Reject bound to exact `payload_hash` (`reviewer_id != proposed_by`) |
| `POST` | `/admin/actions/{action_id}/execute` | Ops / Finance / Super / Gateway | Execute approved action via `PaymentFinancialBridge` / `OrderService.action` |
| `POST` | `/admin/actions/{action_id}/reconcile` | Ops / Finance / Tech / Super | Trigger read-only reconciliation for `UNCERTAIN`/`SUBMITTED` |
| `POST` | `/admin/actions/{action_id}/partner-recovery` | Finance / Super | Create/update `partner_recovery_state` settlement adjustment intent |

### Group 9: Automation Configuration (8 Endpoints — **IMPLEMENTED Phase 2C** — `/api/v1/support/admin/automation`)
| Method | Path | Roles | Purpose | Status |
|---|---|---|---|---|
| `GET` | `/admin/automation/rules` | Tech / Ops / Super | List versioned automation rules | **IMPLEMENTED (2C)** |
| `POST` | `/admin/automation/rules` | Tech / Ops / Super | Create `DRAFT` automation rule (allowlisted actions only; blocks financial/close/loop) | **IMPLEMENTED (2C)** |
| `POST` | `/admin/automation/rules/{rule_id}/simulate` | Tech / Ops / Super | Dry-run against historical `event_inbox` or sample events (`SIMULATED` run, 0 side effects) | **IMPLEMENTED (2C)** |
| `POST` | `/admin/automation/rules/{rule_id}/publish` | Tech / Super | Publish rule version (`DRAFT` -> `PUBLISHED`, OCC `row_version`) | **IMPLEMENTED (2C)** |
| `POST` | `/admin/automation/rules/{rule_id}/kill-switch` | Ops / Tech / Compliance / Super | Immediately toggle `kill_switch` (`rule_id` or `"global"` global circuit breaker, `AUT-04`) | **IMPLEMENTED (2C)** |
| `GET` | `/admin/automation/runs` | Tech / Ops / Super | View `automation_runs` execution history | **IMPLEMENTED (2C)** |
| `GET` | `/admin/automation/dlq` | Tech / Super | List sanitized `dead_letter_jobs` | **IMPLEMENTED (2C)** |
| `POST` | `/admin/automation/dlq/{dlq_id}/replay` | Tech / Super | Authorized replay preserving original `dedupe_key` (`409` on repeat) | **IMPLEMENTED (2C)** |

### Group 10: Internal Event Integration (5 Endpoints — **IMPLEMENTED Phase 2C** — `/api/v1/support/internal`)
| Method | Path | Auth | Purpose | Status |
|---|---|---|---|---|
| `POST` | `/internal/events/ingest` | `INTERNAL_SERVICE` | Verify & persist normalized domain event into `event_inbox` + enqueue job before ACK (`AUT-01`; `409` on conflict) | **IMPLEMENTED (2C)** |
| `GET` | `/internal/events/{event_id}` | `INTERNAL_SERVICE` / `TECHNICAL_ADMIN` / `SUPER_ADMIN` | Inspect inbox event processing state | **IMPLEMENTED (2C)** |
| `POST` | `/internal/workers/run-once` | `INTERNAL_SERVICE` / `TECHNICAL_ADMIN` / `SUPER_ADMIN` | Bounded worker tick (leased w/ `fencing_token` CAS + outbox SLA recovery sweep) | **IMPLEMENTED (2C)** |
| `POST` | `/internal/reconciliation/trigger` | `INTERNAL_SERVICE` / `TECHNICAL_ADMIN` / `SUPER_ADMIN` | Trigger durable SLA lifecycle recovery sweep (`Phase 3A` action reconciliation deferred) | **IMPLEMENTED (2C)** |
| `GET` | `/internal/health` | `INTERNAL_SERVICE` / `TECH` / `OPS` / `SUPER` | Report DB, SLA wiring, kill switch & inbox/job/outbox/DLQ readiness (no secrets) | **IMPLEMENTED (2C)** |

### Group 11: Knowledge Base (6 Endpoints)
| Method | Path | Auth | Purpose |
|---|---|---|---|
| `GET` | `/kb/articles` | Customer / Agent / Partner | Full-text search (`APPROVED` articles filtered by `audience`) |
| `GET` | `/kb/articles/{slug}` | Customer / Agent / Partner | Read approved KB article |
| `GET` | `/admin/kb/articles` | Agent+ | List all KB drafts/versions |
| `POST` | `/admin/kb/articles` | Ops / Supervisor / Super | Create KB article draft |
| `PUT` | `/admin/kb/articles/{article_id}` | Ops / Supervisor / Super | Update draft / create new version |
| `POST` | `/admin/kb/articles/{article_id}/publish` | Supervisor / Super | Transition `DRAFT` -> `APPROVED` |

### Group 12: Reports & Dashboard (8 Endpoints — `/api/v1/support/admin`)
| Method | Path | Roles | Purpose |
|---|---|---|---|
| `GET` | `/admin/dashboard/summary` | Agent+ | Open, unassigned, at-risk, breached counts (`V4.0 Section 12`) |
| `GET` | `/admin/reports/volume` | Supervisor+ | Ticket volume by category, channel, priority |
| `GET` | `/admin/reports/sla-compliance` | Supervisor+ | SLA hit/breach metrics by queue & priority |
| `GET` | `/admin/reports/partners` | Ops / Finance / Supervisor / Super | Partner scorecard: tickets/100 orders, ack SLA, damage/refund rate |
| `GET` | `/admin/reports/skus` | Ops / Compliance / Super | Complaints per SKU (`V4.0 Section 21`) |
| `GET` | `/admin/reports/financial-exposure` | Finance / Super | Refund rate, recovery rate, pending settlements |
| `GET` | `/admin/reports/automation` | Tech / Ops / Super | Automation resolution rate, rule hit counts, DLQ backlog |
| `GET` | `/admin/reports/csat` | Supervisor+ | CSAT average & response distribution |

### Group 13: Audit & Feedback (5 Endpoints)
| Method | Path | Auth / Roles | Purpose |
|---|---|---|---|
| `POST` | `/customer/tickets/{ticket_id}/feedback` | `CustomerPrincipal` | Submit 1–5 CSAT score (`F26`, one per `resolution_cycle`) |
| `GET` | `/customer/tickets/{ticket_id}/feedback` | `CustomerPrincipal` | View submitted feedback if policy allows edit |
| `GET` | `/admin/audit` | Compliance / Tech / Super / Supervisor | Search `support.audit_log` (correlation, ticket, partner, actor) |
| `GET` | `/admin/tickets/{ticket_id}/audit` | Agent+ (redacted) / Supervisor+ | Full ticket audit timeline |
| `GET` | `/admin/notifications/deliveries` | Agent+ / Tech / Super | Inspect `notification_deliveries` state & retry failures (`V4.0 Section 35`) |

---

## 3. Cumulative Implemented Endpoints (Phase 1A..3C + Phase 3ABC Hardening — 111 Operations across 91 OpenAPI Paths)

Implemented in [router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/router.py), [phase1b_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase1b_router.py), [phase2a_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase2a_router.py), [phase2b_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase2b_router.py), [phase2c_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase2c_router.py), [phase3a_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase3a_router.py), [phase3b_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase3b_router.py), and [phase3c_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase3c_router.py) under `/api/v1/support`:

- **Phase 1A Core (`10`):**
  - `POST /customer/tickets`, `GET /customer/tickets`, `GET /customer/tickets/{ticket_id}`
  - `GET /tickets/{ticket_id}/messages`, `POST /tickets/{ticket_id}/messages`
  - `GET /admin/tickets`, `POST /admin/tickets`, `GET /admin/tickets/{ticket_id}`, `POST /admin/tickets/{ticket_id}/transition`, `GET /admin/audit`
- **Phase 1B Additions (`42`):**
  - *Categories & Customer Catalog (`5`):* `GET /customer/categories`, `GET /admin/categories`, `POST /admin/categories`, `PUT /admin/categories/{category_id}`, `DELETE /admin/categories/{category_id}` (hard-delete disabled per `CAT-07`, returns `409`)
  - *Queues, Membership & Agent Availability (`9`):* `GET /admin/queues`, `POST /admin/queues`, `PUT /admin/queues/{queue_id}`, `GET /admin/queues/{queue_id}/members`, `POST /admin/queues/{queue_id}/members`, `DELETE /admin/queues/{queue_id}/members/{agent_id}`, `GET /admin/agents/availability`, `PUT /admin/agents/me/availability`, `PUT /admin/agents/{agent_id}/availability`
  - *Routing Engine (`6`):* `GET /admin/routing-rules`, `POST /admin/routing-rules`, `POST /admin/routing-rules/simulate`, `POST /admin/routing-rules/{rule_id}/simulate`, `POST /admin/routing-rules/{rule_id}/publish`, `POST /admin/routing-rules/{rule_id}/retire`
  - *Ticket Route, Assign, Claim, Relationships & Participants (`10`):* `POST /admin/tickets/{ticket_id}/route`, `POST /admin/tickets/{ticket_id}/assign`, `POST /admin/tickets/{ticket_id}/claim`, `GET /admin/tickets/{ticket_id}/assignments`, `POST /admin/tickets/{ticket_id}/relationships`, `GET /admin/tickets/{ticket_id}/relationships`, `DELETE /admin/tickets/{ticket_id}/relationships/{relationship_id}`, `POST /admin/tickets/{ticket_id}/participants`, `GET /admin/tickets/{ticket_id}/participants`, `DELETE /admin/tickets/{ticket_id}/participants/{participant_id}`
  - *Partner Profiles, Partner Cases, Case Messages & Case History (`12`):* `GET /partners/{partner_id}/profile`, `PUT /partners/{partner_id}/profile`, `GET /partners/{partner_id}/cases`, `POST /partners/{partner_id}/cases`, `GET /partners/{partner_id}/cases/{case_id}`, `POST /partners/{partner_id}/cases/{case_id}/acknowledge`, `POST /partners/{partner_id}/cases/{case_id}/propose-resolution`, `POST /partners/{partner_id}/cases/{case_id}/transition`, `GET /partners/{partner_id}/cases/{case_id}/history`, `GET /partners/{partner_id}/cases/{case_id}/messages`, `POST /partners/{partner_id}/cases/{case_id}/messages`, `GET /admin/tickets/{ticket_id}/partner-cases`
- **Phase 2A Additions (`6`):**
  - *Customer Context & Self-Service (`3`):* `GET /customer/bootstrap`, `GET /customer/contexts`, `POST /customer/self-service/check`
  - *Admin Connector Context, Entity Linking & Reclassification (`3`):* `GET /admin/tickets/{ticket_id}/connector-context`, `POST /admin/tickets/{ticket_id}/link-entity`, `POST /admin/tickets/{ticket_id}/reclassify`
- **Phase 2B Additions (`13`):**
  - *Calendars & SLA Policies (`8`):* `GET /admin/calendars`, `POST /admin/calendars`, `GET /admin/sla-policies`, `POST /admin/sla-policies`, `PUT /admin/sla-policies/{policy_id}`, `POST /admin/sla-policies/{policy_id}/publish`, `POST /admin/sla-policies/{policy_id}/retire`, `POST /admin/sla-policies/simulate`
  - *Escalation Rules, SLA Views & Partner Case SLAs (`5`):* `GET /admin/escalation-rules`, `POST /admin/escalation-rules`, `GET /admin/tickets/{ticket_id}/slas`, `GET /admin/sla/instances`, `GET /partners/{partner_id}/cases/{case_id}/slas`
- **Phase 2C Additions (`13`):**
  - *Automation Rules, Kill Switch, Simulation & DLQ (`8`):* `GET /admin/automation/rules`, `POST /admin/automation/rules`, `POST /admin/automation/rules/{rule_id}/simulate`, `POST /admin/automation/rules/{rule_id}/publish`, `POST /admin/automation/rules/{rule_id}/kill-switch`, `GET /admin/automation/runs`, `GET /admin/automation/dlq`, `POST /admin/automation/dlq/{dlq_id}/replay`
  - *Internal Event Ingestion, Worker & Recovery (`5`):* `POST /internal/events/ingest`, `GET /internal/events/{event_id}`, `POST /internal/workers/run-once`, `POST /internal/reconciliation/trigger`, `GET /internal/health`
- **Phase 3A Additions (`12`):**
  - *Customer Dispute & Cancel (`2`):* `POST /customer/tickets/{ticket_id}/dispute`, `POST /customer/tickets/{ticket_id}/cancel-request`
  - *Resolution Policies, Proposals, Maker-Checker Approvals, Execution, Reconciliation & Partner Recovery (`10`):* `GET /admin/resolution-policies`, `POST /admin/resolution-policies`, `POST /admin/resolution-policies/{policy_id}/versions`, `GET /admin/tickets/{ticket_id}/actions`, `POST /admin/tickets/{ticket_id}/actions`, `GET /admin/approvals/pending`, `POST /admin/actions/{action_id}/approve`, `POST /admin/actions/{action_id}/execute`, `POST /admin/actions/{action_id}/reconcile`, `POST /admin/actions/{action_id}/partner-recovery`
- **Phase 3B Additions (`8` — Hardened `DEF-3B-01..02`):**
  - *Group 2 Ticket Attachments (`3`):* `POST /tickets/{ticket_id}/attachments/upload-url`, `POST /tickets/{ticket_id}/attachments/{attachment_id}/confirm`, `GET /tickets/{ticket_id}/attachments/{attachment_id}/download-url`
  - *Customer Pre-Ticket Staging & Scanner/Compliance (`5`):* `POST /customer/attachments/staging/upload-url`, `POST /customer/attachments/staging/{staged_id}/confirm`, `POST /internal/attachments/{attachment_id}/scan-result` *(now requires bound `{object_key, object_version, sha256, size_bytes, scan_job_id, scan_attempt}`)*, `POST /admin/attachments/{attachment_id}/legal-hold`, `DELETE /admin/attachments/{attachment_id}`
- **Phase 3C Additions & Hardening (`7` — Hardened `DEF-3C-01..03`):**
  - *Deliveries, Templates, Dispatch, Callbacks & Deep Links (`7`):* `GET /admin/notifications/deliveries`, `GET /admin/notifications/templates`, `POST /admin/notifications/templates`, `POST /admin/notifications/deliveries/{delivery_id}/replay`, `POST /internal/notifications/dispatch`, `POST /internal/notifications/callbacks` *(added in Hardening `DEF-3C-02` for idempotent monotonic `SENT`/`DELIVERED`/`FAILED`/`BOUNCED` provider delivery callbacks)*, `GET /notifications/deep-link/{token}`

All `189` implemented endpoints (`162` OpenAPI Support paths, spanning prior `184`/`157` milestone plus `5` Centralized Callback Operations routes in [callback_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/callback_router.py), `21` Group 17 Admin Ops Extensions in [admin_ops_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/admin_ops_router.py), `18` Phase 4A routes in [phase4a_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase4a_router.py), `18` Phase 4C routes in [phase4c_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase4c_router.py), and `17` Human Channels & Callback routes across `16` paths in [callback_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/callback_router.py)) enforce `Cache-Control: no-store`, strict Pydantic `ConfigDict(extra="forbid")` where applicable, fail-closed authentication (`401` by default; `PARTICIPANT_SCOPED` derived solely from trusted canonical `SupportPrincipal` claims with live `ActorAuthorizationProvider` re-verification), explicit ownership/partner isolation, `SEC-03` quarantine + storage identity sealing & `SEC-04` clinical restriction & read audit, `TECHNICAL_ADMIN`/`SUPER_ADMIN`-only correlation trail gating, maker-checker payload/context hash binding + payment cap/order validation (`ACT-02`, `DEF-3A-01..04`), dispatch-proved `POST /internal/notifications/callbacks` (`DEF-3C-04`), context-first chat confirmation nonces + read-only `PRODUCT_DISCOVERY` (`marketplace.search`), masked canonical callback contact refs + audited manual dial `tel:` reveal, complete server-side export `_auth_manifest` verification & visibility revocation, and multi-partner ticket response filtering (`related_callbacks` suppressed for partners). Only proposed unimplemented aliases (`/customer/intake/unverified` deferred pending `DEC-05` OTP policy; optional partner `/tracking`) and deferred post-release Phase 4B (`POST /admin/tickets/{id}/ai/assist`) remain unimplemented.

- **Phase 4A Additions (`18` Operations Implemented — [phase4a_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase4a_router.py)):**
  - *Group 11 Knowledge Base (`7`):* `GET /admin/kb/articles`, `POST /admin/kb/articles`, `PATCH /admin/kb/articles/{article_id}`, `POST /admin/kb/articles/{article_id}/publish`, `POST /admin/kb/articles/{article_id}/retire`, `GET /customer/kb/articles`, `GET /customer/kb/articles/{slug}`.
  - *Group 13 Feedback & Ticket Audit (`3`):* `POST /customer/tickets/{ticket_id}/feedback`, `GET /customer/tickets/{ticket_id}/feedback`, `GET /admin/tickets/{ticket_id}/audit`.
  - *Group 12 Operational, SLA, Partner, Financial, Automation & CSAT Reporting (`8`):* `GET /admin/dashboard/summary`, `GET /admin/reports/volume`, `GET /admin/reports/sla-compliance`, `GET /admin/reports/partners`, `GET /admin/reports/skus`, `GET /admin/reports/financial-exposure`, `GET /admin/reports/automation`, `GET /admin/reports/csat`.
- **Phase 4C Additions (`18` Operations Implemented — [phase4c_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase4c_router.py)):**
  - *Group 14 Customer Conversational Chat (`8`):* `POST /customer/chat/sessions`, `GET /customer/chat/sessions/{session_id}`, `POST /customer/chat/sessions/{session_id}/messages`, `POST /customer/chat/sessions/{session_id}/context`, `POST /customer/chat/sessions/{session_id}/confirm`, `GET /customer/chat/sessions/{session_id}/history`, `POST /customer/chat/sessions/{session_id}/escalate`, `POST /customer/chat/sessions/{session_id}/ticket`.
  - *Group 15 Admin Chat Configuration, Simulation & Handoffs (`10`):* `GET /admin/chat/intent-rules`, `POST /admin/chat/intent-rules`, `POST /admin/chat/intent-rules/{rule_id}/publish`, `POST /admin/chat/intent-rules/{rule_id}/retire`, `GET /admin/chat/flows`, `POST /admin/chat/flows`, `PATCH /admin/chat/flows/{flow_id}/draft`, `POST /admin/chat/flows/{flow_id}/publish`, `POST /admin/chat/simulate`, `GET /admin/chat/handoffs`.
- **Group 16 Human Support Channels, Customer Callbacks & Centralized Callback Operations (`17` Operations across `16` Paths — [callback_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/callback_router.py)):**
  - *Customer Human Channels & Callbacks (`7`):* `GET /customer/human-channels` (launch availability, operating hours, holidays, callback fallback hints without fabricated agents/slots), `POST /customer/live-agent-chat/sessions` (fails cleanly when `LIVE_AGENT_CHAT` disabled, preserves context/transcript & offers callback request), `POST /customer/callbacks` (idempotent + payload-hash check, canonical verified `contact_ref` masked in response, explicit `consent_confirmed`, advisory preferred window + IANA tz, P0 unblocked by closed callback hours, optional ticket/chat linkage or `enquiry_only`), `GET /customer/callbacks`, `GET /customer/callbacks/{callback_id}`, `POST /customer/callbacks/{callback_id}/reschedule`, `POST /customer/callbacks/{callback_id}/cancel`.
  - *Admin Human Channel Configuration & Centralized Callback Operations (`10`):* `GET /admin/human-channels`, `PUT /admin/human-channels/{channel_type}` (enable/disable `CALLBACK_REQUEST`/`LIVE_AGENT_CHAT`, `Asia/Kolkata` Mon–Fri `09:00–18:00` operating hours, holidays, up to 3 `callback_windows` w/ capacity, SLA policy target), `GET /admin/callbacks` (`?legacy_only=true` / filters), `GET /admin/callbacks/queue` (tabs `ALL`/`MY_QUEUE`/`UNASSIGNED`/`DUE_TODAY`/`OVERDUE`/`URGENT_P0`/`FOLLOW_UP`/`LEGACY_OOH`/`COMPLETED`, multi-filter, search, sort, pagination, KPIs, executive & slot workloads), `POST /admin/callbacks/bulk-assign` (Supervisor+ OCC per-item assignment), `GET /admin/callbacks/{callback_id}` (full admin detail w/ redacted agent notes, executive label & lossless `callback_events`), `POST /admin/callbacks/{callback_id}/assign` (`ASSIGNED`/`SCHEDULED` w/ `scheduled_slot_id` capacity enforcement), `POST /admin/callbacks/{callback_id}/attempts` (`13` structured `CallbackAttemptOutcome` values + optional `next_action` `REATTEMPT`/`RESCHEDULE`/`ESCALATE_SAFETY`/`CLOSE_ENQUIRY`/`LINK_TICKET`, lossless `callback_events` history; normal execution restricted to configured operating hours while `is_safety_urgent` remains unblocked), `POST /admin/callbacks/{callback_id}/contact-reveal` (audited manual-dial `tel:` reference; `403` for `COMPLIANCE_OFFICER` & Partners), `POST /admin/callbacks/{callback_id}/link-ticket` (`LINK_EXISTING`, `CREATE_TICKET`, `ESCALATE_SAFETY`).
  - *Separation Note:* `POST /internal/notifications/callbacks` (Group 10/3C) handles **provider notification delivery webhooks** only (`INTERNAL_SERVICE`/`TECHNICAL_ADMIN`/`SUPER_ADMIN`), never customer voice callbacks (`/customer/callbacks*`).
- **Final Engineering Closure Additions (`4` Operations Implemented — [router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/router.py), [callback_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/callback_router.py), [phase3b_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase3b_router.py)):**
  - `GET /customer/suppression-summary`: Privacy-safe customer complaint/dispute/safety suppression projection (`CLEAR` vs `UNRESOLVED_COMPLAINT`) for `HostSupportSuppressionAdapter` (`EngagementCoordinator`).
  - `GET /customer/contact-references`: Customer-owned canonical masked verified `contact_ref` list for voice callback intake (`CS20`).
  - `GET /admin/customers/{customer_id}/erasure-hold`: Compliance-only DPDP account erasure hold check (`RETAIN_IF_HOLD` vs `ELIGIBLE`).
  - `GET /tickets/{ticket_id}/attachments`: Customer/agent/partner-isolated attachment metadata list (`SEC-04` clinical & partner scoping enforced).
- **Group 17 Admin Operations Extensions (`21` Operations across `19` Paths Implemented — [admin_ops_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/admin_ops_router.py) -> `189` Cumulative HTTP Operations across `162` OpenAPI Support Paths):**
  - *Intelligence & Multi-Dim Buckets (`2`):* `GET /admin/dashboard/intelligence` (10 clickable indicators + deterministic P0-first prioritized bucket table + distinct open vs active SLA clock separation + reconciled pending approvals), `GET /admin/buckets` (`dimension=BRAND|ISSUE_CATEGORY|SLA_BREACH|COMBINED` separating `UNATTRIBUTED` vs `BRAND_NOT_APPLICABLE` & partner-scoped views).
  - *Advanced Multi-Filter Search & Eligible Bulk Queue Ops (`2`):* `POST /admin/tickets/search` (19 dimensions, OR within dimension / AND across dimensions, server pagination/sort), `POST /admin/tickets/bulk-operations` (`ASSIGN`/`REASSIGN`/`ESCALATE` w/ per-item OCC `row_version` + `audit_log`; strictly rejects bulk refunds/approvals/auto-resolve with `409`).
  - *Saved Views (`3`):* `GET /admin/views`, `POST /admin/views`, `DELETE /admin/views/{view_id}` (owner/scope isolated, personal default toggle).
  - *9 Extended Default Reports (`9` -> `15` total operational reports alongside Group 12):* `GET /admin/reports/daily-operations`, `GET /admin/reports/ageing`, `GET /admin/reports/resolution-performance`, `GET /admin/reports/agents-queues`, `GET /admin/reports/brands`, `GET /admin/reports/product-safety`, `GET /admin/reports/payment-refunds`, `GET /admin/reports/callbacks`, `GET /admin/reports/notifications`.
  - *Authorized Data Download Centre (`5` across `4` paths):* `POST /admin/exports` (14 explicitly documented datasets distinguishing ticket snapshot vs `AUDIT_HISTORY` full lifecycle, `CONVERSATIONS` metadata vs authorized content, `CALLBACKS` requests vs attempt history, `PARTNER_CASES` vs `FINANCIAL_RESOLUTIONS` recovery, and `AUTOMATION_NOTIFICATIONS` runs vs deliveries; `CSV`/`XLSX`/`PDF` multi-page/`JSON`, no pre-filter `LIMIT 500`, `BOUNDED_SYNCHRONOUS` batch streaming in 250-row pages aborting early via `ExportBoundExceededError` -> durable `FAILED` job w/ `content_bytes=NULL` & `422` without loading unbounded sensitive rows into memory beyond `max_export_rows=5000`, formula escaping & PII redaction), `GET /admin/exports`, `GET /admin/exports/{export_id}` (sanitized client job status excluding `_auth_manifest`), `POST /admin/exports/{export_id}/cancel` (`content_bytes=NULL` purged), `GET /admin/exports/{export_id}/download` (verifies complete server-side `_auth_manifest` + SHA-256 `manifest_digest` without `[:500]` truncation and revalidates live RBAC, partner scope/active profile/record ownership, `CONVERSATIONS`/`EVIDENCE_METADATA` visibility & legal/clinical holds, expiration, and role revocation at download time, failing closed `403` on missing/incomplete/tampered manifests or revoked access).

---

## 4. Scope Addendum & Phase 2B §11 — Proposed Conversational Support APIs *(NOT IMPLEMENTED — Target: Phase 4C)*

Deterministic, LLM-free, **context-first** conversational endpoints. Per the **Phase 2B Section 11 Context-First Customer Care Decision**, Phase 4C converges three interaction modes (guided categories/predefined options, contextual free text, optional ML Kit extraction) into the **same authorized backend workflows**, reuses Phase 2A `ContextResolver` / `/customer/bootstrap` / `/customer/contexts` / `/customer/self-service/check`, prioritizes verified context (`screen context -> active conversation context -> explicit entity refs -> recent activity`), renders dynamic quick actions driven by verified entity state and applicable policy, and resolves intents through an **allowlisted backend Intent-to-API Handler Registry** (never arbitrary configurable URLs). Read-only status/eligibility lookups execute automatically when context is clear; consequential actions always require explicit confirmation and RBAC/financial safeguards; ambiguous context prompts clarification or entity selection. Advanced AI remains optional/deferred and is never required for initial release. All endpoints enforce `Cache-Control: no-store`, `ConfigDict(extra="forbid")`, `session_epoch`/idempotency validation, and strict server-side verification of customer entity ownership.

### Group 14: Customer Conversational Support (8 Proposed Endpoints — `/api/v1/support/customer/chat`)
| Method | Path | Auth | Request / Key Fields | Response / Behaviour |
|---|---|---|---|---|
| `POST` | `/customer/chat/sessions` | `CustomerPrincipal` | `{locale?, entry_context?, initial_domain?, idempotency_key}` | Creates or resumes active session; returns `{session_id, session_epoch, status, current_step, messages, candidate_entities}` |
| `GET` | `/customer/chat/sessions/{session_id}` | `CustomerPrincipal` (owner only) | — | Returns persisted session state, recovery cursor, validated context & flow step (`404` on non-owner) |
| `GET` | `/customer/chat/sessions/{session_id}/messages` | `CustomerPrincipal` (owner only) | `?limit=&cursor=` | Paginated deterministic conversation history (preserves raw customer text + template replies) |
| `POST` | `/customer/chat/sessions/{session_id}/messages` | `CustomerPrincipal` (owner only) | `{raw_text, client_message_id, locale?, selected_quick_action?, ml_kit_candidates?, expected_row_version}` | Scans up to `4,000` chars with clause-aware per-signal EN/HI/Hinglish safety rules (`ML-06`/`ML-07`), defensively sanitizes optional `ml_kit_candidates` (`ML-05` + secret/URI/OTP rejection), triggers **durable automatic `P0` safety ticket creation + `q-safety` routing + pending consequential action suspension** (with `event_outbox` recovery worker) without claiming 24x7 live human staffing, or runs deterministic intent/quick-action lookup; increments `row_version` (`409` on stale version) |
| `POST` | `/customer/chat/sessions/{session_id}/context` | `CustomerPrincipal` (owner only) | `{candidates: [{entity_type, ref_id, source}], row_version}` | Records untrusted client/ML Kit candidates; runs backend ownership/existence checks and returns verification status without exposing foreign orders |
| `POST` | `/customer/chat/sessions/{session_id}/confirm` | `CustomerPrincipal` (owner only) | `{confirmed_entities, selected_action?, confirmation_token, idempotency_key}` | Re-verifies backend ownership (`OrderService`/`Payments`/`Rewards`), runs self-service lookup or prepares evidence/ticket payload |
| `POST` | `/customer/chat/sessions/{session_id}/escalate` | `CustomerPrincipal` (owner only) | `{reason?, attachment_ids?, idempotency_key}` | Marks session `ESCALATED`, creates linked ticket atomically with conversation transcript + verified context, routes to human queue (`SAFETY` prioritized on safety signals) |
| `POST` | `/customer/chat/sessions/{session_id}/ticket` | `CustomerPrincipal` (owner only) | `{ticket_id?, category_code?, subject?, description?, idempotency_key}` | Creates a new ticket or links session transcript/context to an existing owner-verified `ticket_id` |

### Group 15: Admin Conversational Configuration, Simulation & Handoff (7 Proposed Endpoints — `/api/v1/support/admin/chat`)
| Method | Path | Roles | Request / Key Fields | Response / Behaviour |
|---|---|---|---|---|
| `GET` | `/admin/chat/intent-rules` | Ops / Tech / Compliance / Super | `?status=&locale=` | Lists EN/HI/Hinglish intent rules and pinned versions |
| `POST` | `/admin/chat/intent-rules` | Ops / Tech / Compliance / Super | `{rule_code, locale_patterns, entity_hints, safety_flag, priority, target_flow_id}` | Validates deterministic patterns (rejects arbitrary code); saves `DRAFT` rule |
| `GET` | `/admin/chat/flows` | Agent+ (read) / Ops+ | `?domain=&status=` | Lists conversation flows and immutable published versions |
| `POST` | `/admin/chat/flows` | Ops / Tech / Compliance / Super | `{flow_code, name, domain, draft_graph_json, default_category_id}` | Validates acyclic step graph & template references; saves `DRAFT` |
| `POST` | `/admin/chat/flows/{flow_id}/simulate` | Ops / Tech / Compliance / Super | `{sample_messages, locale?, mock_context?}` | Dry-run intent match + step walk with **zero DB ticket/notification/financial side effects** |
| `POST` | `/admin/chat/flows/{flow_id}/publish` | Ops / Supervisor / Super | `{change_summary, row_version}` | Creates immutable `support.chat_flow_versions` snapshot and logs `support.audit_log` |
| `GET` | `/admin/chat/sessions/handoffs` | Agent / Supervisor / Ops / Compliance / Super | `?status=&ticket_id=&limit=&cursor=` | Lists escalated/handed-off chat sessions with ticket traceability & self-service outcome metrics |
