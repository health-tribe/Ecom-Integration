# Customer Support & Resolution Module — Security & RBAC Matrix

## 1. Principals & Identity Scopes

| Principal Type | Identity Source | Scope Enforcement |
|---|---|---|
| `CUSTOMER` | Canonical `CustomerPrincipal(customer_id, session_epoch, verified_channels)` | Strictly `ticket.customer_id == principal.customer_id` and verified entity ownership (`INT-01`). |
| `UNVERIFIED_INTAKE` | Unverified email/phone intake session (`INT-02`) | Restricted ticket creation only; **zero** order, payment, diagnostic, or existing ticket disclosure. |
| `CUSTOMER_CARE` (Agent) | `AdminPrincipal` / `SupportPrincipal` | Assigned queues / non-restricted tickets; **cannot** view `CLINICAL_RESTRICTED` unless authorized, **cannot** approve financial actions (`ACT-02`), **cannot** mutate connector `incidents` in `admin_api.py`. |
| `SUPPORT_SUPERVISOR` | `SupportPrincipal` | Queue reassignment, SLA escalation handling, ticket reopen, maker-checker approval within configured supervisor threshold (if not proposer). |
| `OPERATIONS_ADMIN` | `AdminPrincipal` (`shopify/connector`) | Operational queues, `CANCEL`/`RETURN` provider actions, connector incident actions/retries, routing/SLA config (policy-gated). |
| `FINANCE_ADMIN` | `AdminPrincipal` (`shopify/connector`) | `FINANCE` queue, refund/settlement approvals (maker-checker), `REFUND` actions, `FINANCE` incident actions. |
| `TECHNICAL_ADMIN` | `AdminPrincipal` (`shopify/connector`) | Technical escalations, `Phase 2C` Transaction Explorer & Dashboards, automation/DLQ replay (`TECHNICAL`). |
| `COMPLIANCE_OFFICER` | `SupportPrincipal` | `P0` Food Safety, recalls, adverse reactions, `CLINICAL_RESTRICTED` diagnostic/health evidence, legal hold & DPDP deletion review. |
| `PARTNER_ADMIN` / `PARTNER_AGENT` | Partner Portal / Partner API Principal (`partner_id` bound) | Strictly `partner_cases.partner_id IN principal.partner_ids`, `visibility IN ('CUSTOMER_PUBLIC', 'PARTNER_SHARED')`, line-isolated `scope` only (`SEC-02`). |
| `SUPER_ADMIN` | `AdminPrincipal` | Full administrative & policy publication authority (still subject to `ACT-02` maker-checker: **cannot approve own proposed action**!). |
| `INTERNAL_SERVICE` / `SYSTEM` | Service-to-service / Worker identity | Inbound domain events, SLA/outbox/reconciliation workers; **blocked** from human admin/approval endpoints (`actor_id == 'SYSTEM'` denied per `admin_api.py:128`). |

---

## 2. Capability Permission Matrix

| Capability | Customer | Agent (`CUSTOMER_CARE`) | Supervisor | Ops Admin | Finance Admin | Tech Admin | Compliance | Partner | Super Admin |
|---|---|---|---|---|---|---|---|---|---|
| Create ticket (own entity / orderless) | Allow (`INT-01`) | Allow (on behalf) | Allow | Allow | Allow | Allow | Allow | Deny | Allow |
| View ticket (`CUSTOMER_PUBLIC` thread) | Own only | Queue/Scope | All | All | Finance/All | Tech/All | Safety/All | Own `partner_case` safe summary only | All |
| Post `INTERNAL_ONLY` note | Deny | Allow | Allow | Allow | Allow | Allow | Allow | **Deny** | Allow |
| Post `PARTNER_SHARED` message | Deny | Allow | Allow | Allow | Allow | Allow | Allow | Own `partner_case` only | Allow |
| View `CLINICAL_RESTRICTED` evidence | Own only | **Deny** (unless granted) | Restricted | Deny | Deny | Deny | **Allow** | **Deny** | Audited Allow |
| Upload attachment (signed URL) | Own ticket | Assigned/Queue | Allow | Allow | Allow | Allow | Allow | Own `partner_case` only | Allow |
| Download attachment (requires `scan_status=CLEAN`) | Own public | Queue-scoped | Allow | Allow | Allow | Allow | Allow | `PARTNER_SHARED` on own case only | Allow |
| Assign / Reassign ticket (`ASSIGN`) | Deny | Self-claim only | Allow | Allow | Finance queue | Tech queue | Safety queue | Reassign within partner only | Allow |
| Propose resolution (`CANCEL`/`REFUND`/`RETURN`/`WALLET`) | Request only (`F16`) | Allow (policy-gated) | Allow | Allow | Allow | Deny | Safety hold | Propose on own `partner_case` only | Allow |
| Approve financial action (`action_approvals`) | Deny | Deny | Threshold-gated (`!= proposer`) | Ops-gated (`!= proposer`) | **Allow** (`!= proposer`) | Deny | Recall-gated | **Deny** | **Allow** (`!= proposer`) |
| Execute `OrderService.action` (`CANCEL`/`RETURN`) | Deny | Deny | Via Gateway | **Allow** | Via Gateway | Allow | Deny | **Deny** | Allow |
| Execute `OrderService.action` (`REFUND`) | Deny | Deny | Deny | Deny | **Allow** | Deny | Deny | **Deny** | **Allow** |
| Manage categories / routing / SLA / policies | Deny | Deny | Read | Draft/Publish (config) | Read | Draft/Publish | Safety rules | Deny | **Allow** |
| Manage automation rules & DLQ replay | Deny | Deny | Read | Ops rules | Read | **Allow** | Safety rules | Deny | **Allow** |
| View `Phase 2C` Transaction Explorer (`api_trail`) | **Deny** | **Deny** | **Deny** | Overview/Ops dashboards only | Overview/Ops dashboards only | **Allow** | **Deny** | **Deny** | **Allow** |
| Manage Knowledge Base (`4A`) & Reports (`4A`) | Read `CUSTOMER` KB | Read KB / Reports (scoped) | Draft/Publish/Reports | Draft/Reports | Financial Reports | Draft/Reports | Compliance KB/Reports | Read `PARTNER` KB only (**Deny** global reports) | **Allow** |
| Deterministic Chat & Admin Config/Sim (`4C`) | Own chat sessions (`session_epoch`) | View handoffs | Rules/Flows/Sim/Publish | Deny (unless supervisor/admin) | Deny | Rules/Flows/Sim (`0` DB writes) | Deny | **Deny** (no global handoffs) | **Allow** |
| Human Channels & Callbacks (`CS19`–`CS23`) | Own verified `contact_ref`, own callback CRUD & live-chat check (`session_epoch`), safe milestone tracking | View/assign own queue callbacks, audited manual `tel:` reveal, attempt logging & link/enquiry (`masked` outside reveal) | Bulk assign, manage queue/channels, audited `tel:` reveal, link/escalate | Config channels (`PUT /admin/human-channels/*`) & manage callbacks | Deny config; read own queue only | Config/inspect (`Deny` raw phone reveal) | Safety `P0` priority callbacks unblocked (`403` on raw `contact-reveal`) | **Deny** (no raw customer phone, no `related_callbacks` on ticket detail) | **Allow** |
| Submit CSAT feedback (`F26`) | Own resolved ticket | Deny | Deny | Deny | Deny | Deny | Deny | Deny | Deny |

---

## 3. Isolation, Privacy & AI Guardrails

1. **Cross-Partner Isolation (`SEC-02`, V4.0 Section 13):**
   - If customer order `HT-ORD-1028` has items from `Sipwise` and `Real Dose Labs`, `partner_cases` creates two separate rows.
   - `Sipwise` cannot list, read, receive webhooks/notifications for, or download attachments belonging to `Real Dose Labs`'s subcase—nor see customer health/diagnostic records or other order lines.
2. **Cross-Customer & Session Switch Isolation (`INT-01`, `F24`):**
   - Every Flutter/Customer API request verifies `customer_id == ticket.customer_id` and `session_epoch`. On logout or account switch, client local drafts/uploads are quarantined/cleared and pending network actions bound to the old `session_epoch` are aborted.
   - Deep links (`F27`) always re-verify ownership on the server and return a generic `404`/`403` error ("Request unavailable") without disclosing whether a ticket ID exists for another user.
3. **Attachment Security (`SEC-03`):**
   - Uploaded files go directly to private object storage via short-lived pre-signed PUT URLs with enforced MIME allowlist, max byte size, and SHA-256 verification.
   - Files stay `QUARANTINED` (inaccessible via download URL) until malware scan sets `scan_status = 'CLEAN'`. Download URLs expire quickly (e.g., 120s) and every download emits an `audit_log` event.
4. **Account Deletion with Open Disputes (V4.0 Section 35):**
   - If a customer requests account deletion while a ticket has active disputes, `P0` safety flags, or financial/legal hold (`legal_hold = TRUE`), anonymization/deletion defers to `COMPLIANCE_OFFICER` review rather than destroying evidence required for statutory/settlement audit (enforced in Phase 3B [sqlite_phase3b.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_phase3b.py) `mark_attachment_deleted` & `purge_expired_orphans` blocking purge when `legal_hold = 1`).
5. **Financial Approval & Execution RBAC (Phase 3A + `DEF-3A-01..04` Hardening):**
   - `CUSTOMER_REFUND`, `WALLET_CREDIT`, and `SETTLEMENT_ADJUSTMENT` approvals and executions are restricted strictly to `FINANCE_ADMIN` / `SUPER_ADMIN` (`INTERNAL_SERVICE` permitted only on system execution/reconciliation, never human self-approval; `reviewer_id != proposed_by`, live `ActorAuthorizationProvider.validate_actor_role` check, and live `payload_hash` + `context_snapshot_hash` enforced at service and DB layers). `PARTICIPANT_SCOPED` revocation takes immediate effect and never elevates financial or un-narrowed partner rights.
6. **Notification Deep Links, Bound Scans & Callbacks (`DEF-3B-01`, `DEF-3C-02`, `CS19`–`CS23`):**
   - `/notifications/deep-link/{token}` verifies HMAC signature, expiry, and exact recipient identity/partner scope before returning target navigation metadata, while `notification_deliveries` strips emails, clinical details, and `INTERNAL_ONLY` notes. `POST /internal/attachments/{id}/scan-result` requires `TECHNICAL_ADMIN`/`INTERNAL_SERVICE`/`SUPER_ADMIN` plus verified scan job/object identity binding; `POST /internal/notifications/callbacks` is strictly for **internal provider notification delivery receipts** (`TECHNICAL_ADMIN`/`INTERNAL_SERVICE`/`SUPER_ADMIN`), never customer phone callbacks.
   - Customer voice callback endpoints (`/customer/callbacks*`, `/customer/human-channels`, `/customer/live-agent-chat/sessions`) verify canonical `contact_ref` ownership (`CustomerIdentityProvider.verify_contact_ref`), reject raw unverified phone strings (`422`), never duplicate raw phone numbers in callback storage, return masked `contact_display` only, isolate records strictly by `customer_id`/`session_epoch`, and are administered separately via `/admin/callbacks*` and `/admin/human-channels*`.
5. **Audit Independence:**
   - `support.audit_log` is append-only in PostgreSQL and **completely independent** of `shopify/connector/api_trail.py` (`LocalTrail` 100 MiB quota). Quota pressure in `api_transaction_trail` never blocks support operations or support audit writes.
6. **Optional AI Guardrails (V4.0 Section 15):**
   - AI (`intelligence/`) receives PII-redacted text only, produces `classification_results` (`confidence` 0–1) or `AI_DRAFT` messages requiring human review, **cannot** promise refunds, diagnose medical issues, invent order statuses, or call `Command Gateway` / `PaymentFinancialBridge` / `OrderService.action`.
