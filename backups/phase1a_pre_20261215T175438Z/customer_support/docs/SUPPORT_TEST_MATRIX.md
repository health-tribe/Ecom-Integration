# Customer Support & Resolution Module — Verification & Test Matrix

**Regression Preservation Mandate:** All existing allowlisted tests in `shopify/run_regression.py` (`Python 3.9.6`) — `326 / 326` at Phase 0 inspection, updated to **`355 / 355`** across `26` modules after Phase 3A/4 connector additions — must continue passing untouched after every future support phase. New tests live under `customer_support/tests/` (`unit/`, `integration/`, `contracts/`, `security/`, `e2e/`).

---

## 1. V4.0 Section 35 Acceptance Matrix Mapping

| # | V4.0 Acceptance Scenario | Test Layer | Planned Test ID | Assertion / Expected Outcome |
|---|---|---|---|---|
| 1 | Concurrent create / same idempotency key | Integration + Concurrency | `test_concurrent_ticket_create_same_key` | Parallel `POST /customer/tickets` with identical key+payload creates 1 row and returns identical `ticket_id`/`ticket_number`; changed payload returns `409`. |
| 2 | Two agents claim same ticket | Integration + Concurrency | `test_concurrent_agent_claim_one_winner` | Partial unique index `uq_one_active_assignment` + `row_version` CAS ensures 1 winner (`200`), loser gets `409`. |
| 3 | Partner tries another partner's case | Security | `test_cross_partner_case_and_evidence_denied` | Partner A querying/messaging/downloading Partner B's `partner_case_id` (even on same order) receives `403`/`404` with zero metadata disclosure. |
| 4 | Webhook replay after success | Integration / Automation | `test_event_inbox_replay_after_success` | Re-ingesting `(source, source_event_id)` hits `UNIQUE(source, source_event_id)` -> `DUPLICATE`; zero duplicate actions, messages, or notifications. |
| 5 | Refund success but response lost (`UNCERTAIN`) | Contracts / Recovery | `test_refund_timeout_reconciles_no_double_refund` | Timeout leaves `execution_state = 'UNCERTAIN'`; `reconciliation_worker` queries `PaymentFinancialBridge` with same `command_key` and completes without executing a second refund. |
| 6 | Order changes during approval | Integration / Finance | `test_stale_approval_invalidated_on_order_change` | Order remaining refundable drops or payload changes between `propose` and `execute` -> `payload_hash` / `ACT-01` recheck fails (`409`), approval marked `INVALIDATED`. |
| 7 | Partial shipment and cancellation | Contracts / Commerce | `test_partial_shipment_cancel_eligible_lines_only` | Only unfulfilled/eligible line/quantity is submitted for cancellation; shipped lines remain intact. |
| 8 | Worker crashes after DB commit | Integration / Worker | `test_worker_lease_expiry_and_fencing_token` | Leased job in `support.jobs` expires (`lease_until < NOW()`); next worker increments `fencing_token` and completes idempotently via inbox/outbox dedupe. |
| 9 | Notification provider unavailable | Integration / Resilience | `test_notification_failure_does_not_rollback_ticket` | `NotificationDeliveryProvider` failure keeps ticket valid, marks `notification_deliveries` retryable/`DEAD_LETTER`, exposes failure to agent. |
| 10 | Policy update mid-ticket | Unit / Integration | `test_policy_update_does_not_affect_open_tickets` | Publishing new `policy_versions` v2 leaves open ticket bound to `policy_version_id` v1 unless explicitly migrated with audit entry. |
| 11 | Evidence upload interrupted | Integration / Cleanup | `test_interrupted_evidence_quarantined_and_cleaned` | Unconfirmed or `QUARANTINED` attachment returns `409`/`403` on download; orphan cleanup removes unconfirmed entries after TTL. |
| 12 | AI unavailable or low confidence | Unit / Integration | `test_ai_unavailable_falls_back_to_deterministic_triage` | Simulated AI timeout/disabled falls back to `DETERMINISTIC` rules; ticket creation and routing succeed unblocked. |
| 13 | Account deletion request with open dispute | Security / Compliance | `test_account_deletion_blocked_by_legal_hold_dispute` | Active dispute / `P0` safety / `legal_hold = TRUE` prevents auto-purge and routes to `COMPLIANCE_OFFICER` review. |
| 14 | Mass event replay / outage | Integration / Automation | `test_mass_incident_links_tickets_without_duplicate_incidents` | 100 dispatch failure events sharing incident fingerprint link to 1 `INTEGRATION_INCIDENT` while tracking individual customer tickets. |

---

## 2. Additional Mandatory Test Suites (Phase 0B Requirements)

| Category | Key Scenarios Covered | Target Phase |
|---|---|---|
| **Python 3.9 Compatibility** | AST check banning PEP 604 `X \| Y` runtime annotations + execution in Python `3.9.6` (`shopify/.venv/bin/python`). | All phases |
| **Connector Regression Preservation** | Execute `./shopify/.venv/bin/python shopify/run_regression.py` -> assert **355 passed** across `26` allowlisted modules unchanged (preserving `326` as historical Phase 0 baseline). | All phases |
| **Orderless & Multi-Domain Intake** | Payment w/o order (`F19`), Rewards/Challenge (`F20`), Diagnostics/Device (`F21`), Account, General without `order_id`. | Phase 1A / 2A |
| **Unverified Intake & Ownership (`INT-01`, `INT-02`)** | Unverified intake discloses zero order/ticket details; foreign `order_id` or deep link (`F27`) returns generic `404`/`403`. | Phase 1A / 4A |
| **RBAC & Maker-Checker (`ACT-02`)** | Self-approval rejected (`reviewer_id == proposed_by`); `CUSTOMER_CARE` blocked from financial approval & `CLINICAL_RESTRICTED`; `INTERNAL_ONLY` hidden from customer & partner. | Phase 1A / 3A |
| **SLA & Business Calendar (`SLA-01`, `SLA-02`)** | `Asia/Kolkata` business hours & holidays, `WAITING_CUSTOMER` pause/resume, continuous `P0` safety clock (never paused), partner delay does not pause customer SLA, reopen creates `generation + 1` preserving breach history. | Phase 2B |
| **Financial & Mirror Consistency (`ACT-01`..`ACT-04`)** | Customer refund via Health Tribe Payments decoupled from partner settlement recovery; Shopify mirror does not double-refund; `CANCELLATION_SUBMITTED` awaits verification. | Phase 3A |
| **Automation Governance (`AUT-04`)** | Rule dry-run simulation produces no side effects; cooldown & `max_executions_per_ticket` prevent self-trigger loops; `kill_switch` halts rule immediately. | Phase 2C |
| **Audit Quota Independence** | Saturating `shopify` `LocalTrail` quota (`100 MiB`) still allows `support.audit_log` writes and ticket operations. | Phase 2A |
| **Flutter Contract & E2E (`V4.0 §39.11`)** | Typed responses for `F01`–`F27`, dynamic form schema evolution, account-switch `session_epoch` invalidation (`F24`), upload cancel/retry (`F06`), dispute & CSAT (`F15`, `F25`, `F26`). | Phase 5A |

---

## 3. Mandatory PostgreSQL, Concurrency, Lease, Security & Financial Recovery Scenarios (Phase 0B)

| ID | Mandatory Scenario | Test Layer | Planned Test ID | Assertion / Expected Outcome | Target Phase |
|---|---|---|---|---|---|
| **M01** | PostgreSQL transaction isolation, concurrent row locking, partial unique indexes & atomic outbox commits | Integration / PG | `test_pg_isolation_for_update_partial_unique_atomic_outbox` | `SERIALIZABLE` / `READ COMMITTED` + `SELECT ... FOR UPDATE`, partial unique indexes (`uq_one_active_assignment`, `uq_active_sla_timer`, `source_event_key`), and rollback atomicity ensure zero orphan `event_outbox` rows or double active assignments under race. | Phase 1A / 5B |
| **M02** | Expired worker leases & stale worker commit rejection via fencing tokens | Integration / Worker | `test_expired_lease_fencing_token_rejects_stale_worker` | Worker A claims job (`fencing_token = 1`); lease expires; Worker B reclaims (`fencing_token = 2`); delayed Worker A attempt with `fencing_token = 1` updates `0` rows (`Conflict`) and aborts without duplicate side effects. | Phase 2B / 2C |
| **M03** | Concurrent partial refunds, cumulative refund limits (`ACT-01`) & refundable quantity constraints | Integration / Concurrency | `test_concurrent_partial_refunds_enforce_cumulative_cap_and_qty` | Concurrent partial refund proposals exceeding `remaining_refundable` or `line.refundable_quantity` are serialized/rejected (`409`); total refunded never exceeds `total_paid`. | Phase 3A |
| **M04** | Out-of-order events, conflicting event payloads & recurring issues after ticket closure | Integration / Automation | `test_out_of_order_conflicting_events_and_post_close_recurrence` | Older `source_version`/`source_occurred_at` marked `STALE` without regression; same timestamp + conflicting payload marked `RECONCILE`/alerted; post-closure recurrence creates new linked follow-up/reopen per policy without overwriting prior SLA/audit history. | Phase 2C |
| **M05** | Cross-account attachment access & pending request replay after session changes | Security / Auth | `test_cross_account_attachment_and_session_epoch_replay_blocked` | Switching accounts or expiring `session_epoch` rejects pre-signed upload/download and replays bound to the old session (`401`/`403`) with zero cross-account draft/file leak. | Phase 3B / 5A |
| **M06** | Notification deep-link ownership validation | Security / E2E | `test_notification_deep_link_ownership_validation` | Opening deep link (`/customer/tickets/{id}`) as unauthenticated user prompts re-auth (`F24`); opening as another verified `CustomerPrincipal` returns generic `404` ("Request unavailable") with zero title/status disclosure (`F27`). | Phase 3C / 5A |
| **M07** | External financial execution success followed by local persistence failure | Recovery / Resilience | `test_external_refund_succeeded_local_persist_failed_reconciles` | Simulated DB commit failure after `PaymentFinancialBridge.execute_customer_refund` succeeds leaves action `UNCERTAIN`/`DISPATCHING`; `reconciliation_worker` queries `PaymentFinancialBridge.reconcile_refund(command_key)` and converges locally without issuing a second refund. | Phase 3A |
| **M08** | Recurring customer update SLA timers, calendar versioning & simultaneous SLA breaches | Unit / Integration | `test_recurring_customer_update_calendar_version_and_multi_breach` | `CUSTOMER_UPDATE` resets via `CYCLE_RESET` on public update; editing `business_calendars` creates `v+1` without mutating open ticket deadlines; simultaneous `FIRST_RESPONSE` + `PARTNER_ACK` + `RESOLUTION` breaches log distinct idempotent `sla_events` (`ESC:{id}:{gen}:{level}`). | Phase 2B |
| **M09** | Separation of customer account deletion from lawful retention of dispute/compliance records | Security / Compliance | `test_account_deletion_preserves_legal_hold_dispute_and_safety_evidence` | Account deletion request anonymizes non-held profile fields while retaining `legal_hold = TRUE` dispute/financial/safety tickets, attachments, and `audit_log` under `COMPLIANCE_OFFICER` lock. | Phase 3B / 5B |
| **M10** | Failure recovery when approval succeeds but downstream execution remains uncertain | Integration / Recovery | `test_approved_action_execution_uncertain_reconciles_no_blind_retry` | `action_approvals` records `APPROVED` bound to `payload_hash`; downstream timeout sets `execution_state = 'UNCERTAIN'` (`CANCELLATION_SUBMITTED` / `UncertainWriteError`); blind retry blocked (`409`), reconciliation resolves via `FinancialRecovery`/`PaymentFinancialBridge`. | Phase 3A |
