# Customer Support Module — Phase 1B Implementation & Verification Report

**Module:** `customer_support/` (independent sibling of `shopify/`)  
**Phase:** 1B — Segregation: Dynamic Categories, Forms, Queues, Routing, Assignments, Partner Support, Relationships & Participants  
**Runtime:** Python `3.9.6` (`./shopify/.venv/bin/python`)  
**Pre-Phase 1B Manifest:** [PRE_PHASE1B_MANIFEST.json](file:///Users/nirmalapanchole/health-tribe-integrations/backups/phase1b_pre_20261216T014407Z/PRE_PHASE1B_MANIFEST.json)  

---

## Executive Cumulative Summary

| Metric | Phase 1A | Phase 1B Added | Cumulative Total | Verification Source |
|---|---|---|---|---|
| **Implemented HTTP Endpoints** | 10 | 42 | **52** (`/api/v1/support/*`) | [router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/router.py), [phase1b_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase1b_router.py) |
| **Physical SQLite Reference Tables** | 7 | 12 | **19** | [sqlite_reference.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_reference.py), [sqlite_phase1b.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_phase1b.py) |
| **Domain Models (Dataclasses)** | 11 | 15 | **26** (+ `30` domain enums) | [models.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/models.py), [phase1b_models.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/phase1b_models.py), [enums.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/enums.py) |
| **Functional Rules Enforced** | 11 (`INT-01..03`, `SEC-01..04`, `STA-01..03`, `ACT-02`) | 40 (`CAT-01..08`, `QUE-01..06`, `RTE-01..08`, `ASN-01..08`, `PAR-01..10`) | **51** named operational rules (`15/25` V4.0 cross-cutting rules active) | Enforced across domain services, RBAC & DB constraints |
| **New & Modified Files (vs PRE_PHASE1B)** | 43 baseline files | +21 new, 17 modified | **64** files in `customer_support/` | Verified against `PRE_PHASE1B_MANIFEST.json` |
| **Customer Support Tests** | 18 (5 modules) | **13** (6 modules) | **31** (11 allowlisted modules) | `./shopify/.venv/bin/python customer_support/run_support_regression.py` |
| **Shopify Connector Tests** | 355 (26 modules) | 0 (by support); +9 external (`test_final_stage.py`) | **364** (27 allowlisted modules) | `./shopify/.venv/bin/python shopify/run_regression.py` |
| **Pyrefly Static Analysis Errors** | 0 | 0 | **0** (`1` warning in `sqlite_reference.py:226`) | `pyrefly check customer_support` |

---

## 1. Files Added and Modified (Compared Against `PRE_PHASE1B_MANIFEST.json`)

### Added Files (21 New Files: 20 Python + 1 Implementation Report)
1. [phase1b_models.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/phase1b_models.py)
2. [categories/__init__.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/categories/__init__.py)
3. [categories/service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/categories/service.py)
4. [queues/__init__.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/queues/__init__.py)
5. [queues/service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/queues/service.py)
6. [routing/__init__.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/routing/__init__.py)
7. [routing/service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/routing/service.py)
8. [tickets/assignments.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/tickets/assignments.py)
9. [partner_cases/__init__.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/partner_cases/__init__.py)
10. [partner_cases/service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/partner_cases/service.py)
11. [phase1b_repositories.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/phase1b_repositories.py)
12. [sqlite_phase1b.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_phase1b.py)
13. [phase1b_schemas.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase1b_schemas.py)
14. [phase1b_router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/phase1b_router.py)
15. [test_categories_and_forms.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/tests/test_categories_and_forms.py)
16. [test_queues_and_routing.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/tests/test_queues_and_routing.py)
17. [test_assignments_concurrency.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/tests/test_assignments_concurrency.py)
18. [test_partner_cases.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/tests/test_partner_cases.py)
19. [test_relationships_and_participants.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/tests/test_relationships_and_participants.py)
20. [test_phase1b_api.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/tests/test_phase1b_api.py)
21. [PHASE_1B_IMPLEMENTATION_REPORT.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/PHASE_1B_IMPLEMENTATION_REPORT.md)

### Modified Existing Files (17 Files: 9 Code/Test Files + 8 Handover Docs)
- **Code & Test Files (`9`):** [enums.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/enums.py), [tickets/service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/tickets/service.py), [contracts.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/integrations/contracts.py), [reference_adapters.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/integrations/reference_adapters.py), [authorization.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/middleware/authorization.py), [schemas.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/schemas.py), [router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/router.py), [run_support_regression.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/run_support_regression.py), [test_integrations_and_isolation.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/tests/test_integrations_and_isolation.py).
- **Documentation Updated (`8`):** [SUPPORT_MEMORY.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/SUPPORT_MEMORY.md), [SUPPORT_API_REGISTRY.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_API_REGISTRY.md), [SUPPORT_DATABASE_DESIGN.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_DATABASE_DESIGN.md), [SUPPORT_FUNCTIONAL_TRACEABILITY.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_FUNCTIONAL_TRACEABILITY.md), [SUPPORT_TEST_MATRIX.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_TEST_MATRIX.md), [SUPPORT_IMPLEMENTATION_PLAN.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_IMPLEMENTATION_PLAN.md), [SUPPORT_CONTRACT_MATRIX.json](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_CONTRACT_MATRIX.json), [SUPPORT_DEPENDENCY_BACKLOG.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_DEPENDENCY_BACKLOG.md).

---

## 2. Actual API Endpoint Inventory (52 Cumulative Endpoints)

All `52` HTTP route+method pairs live under `/api/v1/support`, enforce fail-closed authentication (`401`), Pydantic `ConfigDict(extra="forbid")`, and `Cache-Control: no-store`.

- **Phase 1A Core (`10`):**
  `POST /customer/tickets`, `GET /customer/tickets`, `GET /customer/tickets/{ticket_id}`, `GET /tickets/{ticket_id}/messages`, `POST /tickets/{ticket_id}/messages`, `GET /admin/tickets`, `POST /admin/tickets`, `GET /admin/tickets/{ticket_id}`, `POST /admin/tickets/{ticket_id}/transition`, `GET /admin/audit`.
- **Phase 1B Customer Catalog (`1`):**
  `GET /customer/categories` (active, customer-visible only; `CAT-05`).
- **Phase 1B Categories & Routing Config (`10`):**
  `GET /admin/categories` (`INTERNAL_AGENT_ROLES` only), `POST /admin/categories`, `PUT /admin/categories/{category_id}`, `DELETE /admin/categories/{category_id}` (`409` per `CAT-07`), `GET /admin/routing-rules`, `POST /admin/routing-rules`, `POST /admin/routing-rules/simulate`, `POST /admin/routing-rules/{rule_id}/simulate`, `POST /admin/routing-rules/{rule_id}/publish`, `POST /admin/routing-rules/{rule_id}/retire`.
- **Phase 1B Queues, Members & Agent Availability (`9`):**
  `GET /admin/queues`, `POST /admin/queues`, `PUT /admin/queues/{queue_id}`, `GET /admin/queues/{queue_id}/members`, `POST /admin/queues/{queue_id}/members`, `DELETE /admin/queues/{queue_id}/members/{agent_id}`, `GET /admin/agents/availability`, `PUT /admin/agents/me/availability`, `PUT /admin/agents/{agent_id}/availability`.
- **Phase 1B Ticket Operations (`10`):**
  `POST /admin/tickets/{ticket_id}/route`, `POST /admin/tickets/{ticket_id}/assign`, `POST /admin/tickets/{ticket_id}/claim`, `GET /admin/tickets/{ticket_id}/assignments`, `POST /admin/tickets/{ticket_id}/relationships`, `GET /admin/tickets/{ticket_id}/relationships`, `DELETE /admin/tickets/{ticket_id}/relationships/{relationship_id}`, `POST /admin/tickets/{ticket_id}/participants`, `GET /admin/tickets/{ticket_id}/participants`, `DELETE /admin/tickets/{ticket_id}/participants/{participant_id}`.
- **Phase 1B Partner Profiles & Subcases (`12`):**
  `GET /partners/{partner_id}/profile`, `PUT /partners/{partner_id}/profile`, `GET /partners/{partner_id}/cases`, `POST /partners/{partner_id}/cases`, `GET /partners/{partner_id}/cases/{case_id}`, `POST /partners/{partner_id}/cases/{case_id}/acknowledge`, `POST /partners/{partner_id}/cases/{case_id}/propose-resolution`, `POST /partners/{partner_id}/cases/{case_id}/transition`, `GET /partners/{partner_id}/cases/{case_id}/history`, `GET /partners/{partner_id}/cases/{case_id}/messages`, `POST /partners/{partner_id}/cases/{case_id}/messages`, `GET /admin/tickets/{ticket_id}/partner-cases`.

---

## 3. Actual Persistence Table Inventory (19 Physical SQLite Reference Tables)

- **Phase 1A (`7`):** `policy_versions` (append-only trigger), `tickets` (UNIQUE `(customer_id, idempotency_key)`), `ticket_entity_links`, `ticket_messages`, `ticket_status_history` (append-only trigger), `audit_log` (append-only trigger), `event_outbox`.
- **Phase 1B (`12`):**
  1. `ticket_categories` — self-parent FK, level/visibility CHECKs, unique `code`.
  2. `queues` — self-fallback FK, partner-scope CHECK (`scope <> 'PARTNER' OR partner_id IS NOT NULL`), unique `code`.
  3. `queue_members` — `UNIQUE(queue_id, agent_id)`, `CHECK(max_concurrent > 0)`.
  4. `agent_availability` — `state` CHECK, non-negative capacity/workload CHECKs, `row_version`.
  5. `routing_rules` — `UNIQUE(code, version)`, partial unique index `uq_routing_rule_active_code WHERE active = 1`, eval index `(active, status, is_safety_override DESC, priority ASC, id ASC)`.
  6. `classification_results` — deterministic routing rule provenance linked to `tickets` and `routing_rules`.
  7. `ticket_assignments` — partial unique index `uq_one_active_assignment ON ticket_assignments(ticket_id) WHERE ended_at IS NULL`.
  8. `partner_profiles` — unique `partner_id`, `portal_mode` CHECK.
  9. `partner_cases` — `UNIQUE(ticket_id, partner_id, scope_key)`, `status` CHECK, `row_version`, pinned historical attribution (`connection_id`, `provider`), SLA reference fields (`sla_policy_ref`, `first_response_due_at`, `resolution_due_at`).
  10. `partner_case_history` — immutable log guarded by `trg_partner_case_history_no_update` and `trg_partner_case_history_no_delete`.
  11. `ticket_relationships` — `CHECK(ticket_id <> related_ticket_id)`, `UNIQUE(ticket_id, related_ticket_id, relation_type)`.
  12. `ticket_participants` — partial unique active index `uq_ticket_participant_active ON ticket_participants(ticket_id, actor_id, participant_role) WHERE revoked_at IS NULL`.

---

## 4. Domain Models & Services (`26` Domain Models + `30` Enums + `16` External Protocols)

- **Phase 1A Models (`11`):** `SupportPrincipal`, `PolicyVersionRef`, `TicketEntityLink`, `TicketCreateRequest`, `Ticket`, `TicketMessage`, `TicketStatusHistoryEntry`, `PartnerCaseContract`, `ResolutionIntent`, `ActionApprovalRecord`, `AuditLogEntry`.
- **Phase 1B Models (`15`):** `FormFieldDef`, `FormSchemaDef`, `TicketCategory`, `SupportQueue`, `QueueMember`, `AgentAvailability`, `RoutingRule`, `RoutingDecision`, `ClassificationResult`, `TicketAssignment`, `PartnerProfile`, `PartnerCase`, `PartnerCaseHistoryEntry`, `TicketRelationship`, `TicketParticipant`.
- **Services:** `TicketService` (updated with optional category, partner-case, participant & positive financial-intent checks), `CategoryService`, `QueueService`, `RoutingEngine`, `AssignmentService`, `RelationshipService`, `ParticipantService`, `PartnerSupportService`.
- **Integration Contracts:** Extended `ActorAuthorizationProvider` (`validate_actor_role`) and added `PartnerRegistryProvider` (`FailClosedPartnerRegistryProvider` + test-only `InMemoryReferencePartnerProvider`).

---

## 5. Review Verification Scenarios & Verified Defects Corrected

Every item raised during Phase 1B security and review verification was audited against the codebase, fixed where deficient, and verified with dedicated tests:

1. **Cross-customer parent, child & duplicate relationship restrictions:**
   - *Defect Found & Fixed:* `RelationshipService.create_relationship` previously permitted linking two different customers' tickets (`t1.customer_id != t2.customer_id`) on non-incident relationships. Fixed to reject `t1.customer_id != t2.customer_id` with `OwnershipMismatchError` for `PARENT`, `CHILD`, `DUPLICATE`, `RECURRENCE`, and `RELATED`, allowing cross-customer linkage strictly for `MASS_INCIDENT_ROOT` with mandatory valid `incident_ref`.
2. **Canonical identity and role validation when adding participants:**
   - *Defect Found & Fixed:* `ParticipantService.add_participant` accepted unverified `actor_id` and role combinations. Fixed by extending `ActorAuthorizationProvider` with `validate_actor_role(actor_id, participant_role, partner_id=...)` (fail-closed `False` default on `FailClosedActorAuthorizationProvider`, canonical role & partner matching on `InMemoryReferenceActorProvider`) and verifying `CUSTOMER` participants against `CustomerIdentityProvider.verify_entity_ownership(..., EntityType.ACCOUNT, ...)` (`FailClosedIdentityProvider` raises `503 CanonicalContractUnavailableError`).
3. **Immediate revocation of participant-derived access:**
   - *Defect Found & Fixed:* Revoking a participant (`revoked_at` set) previously only updated the row without revoking live ticket/message/attachment collaboration permissions. Wired active (`revoked_at IS NULL`) participant resolution (`ParticipantService.get_active_participant_for_actor`) into `TicketService` (`get_admin_ticket`, `list_messages`, `post_message`) and `require_attachment_access` so a scoped specialist granted temporary `INTERNAL_SPECIALIST` access loses read/reply access **immediately** (`403`) on `revoke_participant`, while never bypassing `CLINICAL_RESTRICTED` or financial approval rules.
4. **HTTP-level message, relationship, and attachment isolation:**
   - *Verified & Tested:* `test_phase1b_api.py` now exercises HTTP `GET/POST /tickets/{id}/messages` cross-customer `404`, `CUSTOMER` `INTERNAL_ONLY` message `403`, stripped `INTERNAL_ONLY` notes on customer and partner GETs, `PARTNER` `403` on `/admin/tickets/{id}/relationships`, `PARTNER` `403` on `/admin/categories`, and immediate HTTP `403` after deleting a participant (`DELETE /admin/tickets/{id}/participants/{pid}`). Attachment authorization (`require_attachment_access`) is enforced and unit-verified across quarantined, cross-customer, cross-partner, scoped internal-agent, and clinical-restricted paths; Group 2 `/tickets/{id}/attachments/*` HTTP upload/download routes remain deferred to **Phase 3B** per [SUPPORT_IMPLEMENTATION_PLAN.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_IMPLEMENTATION_PLAN.md) (confirmed `404` when unmounted).
5. **Concurrent relationship creation and cycle prevention:**
   - *Defect Found & Fixed:* BFS cycle detection previously ran prior to acquiring `BEGIN IMMEDIATE` in `SQLitePhase1BRepository.create_relationship`, leaving a TOCTOU race if two requests simultaneously added closing edges. Fixed by executing the cycle BFS INSIDE `BEGIN IMMEDIATE` (`check_cycle_types` parameter), verified by `test_concurrent_relationship_cycle_prevention_on_temp_sqlite_file` across two independent file-DB connections behind a thread barrier.
6. **INR financial intent validation and unauthorized approval rejection:**
   - *Defect Found & Fixed:* `PartnerSupportService.propose_resolution` previously stored unvalidated `amount`/`currency` pairs and `TicketService.propose_resolution_intent` allowed omitting amount/currency on `CUSTOMER_REFUND`/`WALLET_CREDIT`/`SETTLEMENT_ADJUSTMENT`. Fixed both to invoke `validate_money_string` and require positive (`> 0.00`) amounts for monetary actions. Tested `"INR"` (`499.00 INR`) valid, `"-50.00 INR"`, `"0.00 INR"`, `"10.123 INR"`, lowercase `"inr"`, missing currency rejected, and unauthorized approvals rejected across `CUSTOMER`, `CUSTOMER_CARE`, `OPERATIONS_ADMIN` (`CUSTOMER_REFUND`), `TECHNICAL_ADMIN`, `COMPLIANCE_OFFICER`, `PARTNER_ADMIN`, `INTERNAL_SERVICE`, self-approval, and payload-hash tamper.
7. **Independent-connection SQLite concurrency tests:**
   - Verified both `test_concurrent_claims_on_temp_sqlite_file_yield_exactly_one_winner` and `test_concurrent_relationship_cycle_prevention_on_temp_sqlite_file` opening separate `sqlite3` connections per worker thread against temporary `.sqlite3` files (`tmp_path`). Production PostgreSQL `SELECT ... FOR UPDATE` / `READ COMMITTED` testing (`M01`) remains mandatory for Phase 5B.
8. **Partner and scoped internal agent authorization across all new service and API entry points:**
   - *Defects Found & Fixed:* Hardened `CategoryService.list_admin_categories` (`INTERNAL_AGENT_ROLES` only; blocked `PARTNER_*`), plus scoped internal agent (`verified.partner_ids`) checks across `QueueService` (`create/deactivate/list/get_queue`, `upsert/remove/list_members`, `set/list_agent_availability`), `RoutingEngine` (`create/publish/retire/list_rules`, `simulate`), `AssignmentService` (`assign_ticket`, `claim_ticket`, `get_active_assignment`, `list_assignment_history`), `RelationshipService`, `ParticipantService`, `PartnerSupportService.upsert_partner_profile`, and `require_attachment_access`.

---

## 6. Routing Decision & Multi-Partner Examples

- **Compliance Precedence & Partner Guard (`RTE-02`/`RTE-04`/`RTE-05`):** Active `is_safety_override=True` rule at priority `100` overrides ordinary commerce rule at priority `1` for food-safety incidents (`RULE_FOOD_SAFETY` -> `COMPLIANCE` queue). A partner rule (`domain_category=DELIVERY`, `partner_id=p1`) refuses to route into `PARTNER_P1` when `partner_id` is absent, defaulting cleanly to `MANUAL_TRIAGE`.
- **Multi-Partner Master Ticket (`PAR-01`..`PAR-10`):** One customer master ticket links `ord-pa` (`partner-a`, `shopify`) and `ord-pb` (`partner-b`, `custom_api`). Dispatched `case_a` and `case_b` isolate `entity_refs` and `PARTNER_SHARED` messages per partner; `partner-a` resolving leaves `case_b` `OPEN` and blocks master `RESOLVED` until `case_b` also resolves; historical `connection_id` and `provider` stay pinned when registry attributes change.

---

## 7. Complete Functional Traceability Matrix Summary

Detailed 1:1 traceability for all **27 Flutter screens (`F01`–`F27`)**, **38 V4.0 logical capabilities (`37` enumerated tables + integration incident linkage)**, and **25 cross-cutting rules** lives in [SUPPORT_FUNCTIONAL_TRACEABILITY.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_FUNCTIONAL_TRACEABILITY.md) and [SUPPORT_TEST_MATRIX.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_TEST_MATRIX.md). Status by capability group after Phase 1B:

| V4.0 Capability Area | Tables / Rules | Implemented Status | Primary Verification Tests |
|---|---|---|---|
| **Core Tickets & Lifecycle** (`F02`, `F07`, `F08`, `F10`–`F12`, `F15`) | `tickets`, `ticket_entity_links`, `ticket_messages`, `ticket_status_history`, `policy_versions`, `audit_log`, `event_outbox`; `INT-01..03`, `SEC-01..04`, `STA-01..03`, `ACT-02` | **Implemented (Phase 1A+1B)** | `test_domain_models.py`, `test_lifecycle_and_tickets.py`, `test_security_and_rbac.py`, `test_api_and_persistence.py` |
| **Categories & Dynamic Forms** (`F03`, `F05`, `F22`) | `ticket_categories`, `classification_results`; `CAT-01..08` | **Implemented (Phase 1B)** | `test_categories_and_forms.py`, `test_phase1b_api.py` |
| **Queues, Membership & Availability** | `queues`, `queue_members`, `agent_availability`; `QUE-01..06` | **Implemented (Phase 1B)** | `test_queues_and_routing.py`, `test_assignments_concurrency.py`, `test_phase1b_api.py` |
| **Deterministic Routing & Simulation** | `routing_rules`, `classification_results`; `ROU-01..04`, `RTE-01..08` | **Implemented (Phase 1B)** | `test_queues_and_routing.py`, `test_phase1b_api.py` |
| **Assignments, Concurrency, Relationships, Participants** | `ticket_assignments`, `ticket_relationships`, `ticket_participants`; `ASN-01..08` | **Implemented (Phase 1B)** | `test_assignments_concurrency.py`, `test_relationships_and_participants.py`, `test_phase1b_api.py` |
| **Partner Profiles & Subcases** (`F18`) | `partner_profiles`, `partner_cases`, `partner_case_history`; `PAR-01..10` | **Implemented (Phase 1B)** | `test_partner_cases.py`, `test_phase1b_api.py` |
| **Live Domain Middleware (`2A`), SLA (`2B`), Automation (`2C`), Financial (`3A`), Evidence (`3B`), Notifications (`3C`), KB/Reports (`4A`), AI (`4B`), Flutter/Admin (`5A`), PG Cutover (`5B`)** | Remaining 18 tables; `SLA-01..02`, `AUT-01..04`, `ACT-01/03/04`, `F01`/`F04`/`F06`/`F13`/`F14`/`F16`/`F17`/`F19`–`F21`/`F23`–`F27` | **Deferred to Phases 2A–5B** (interfaces/fail-closed contracts defined) | Target acceptance suites in `SUPPORT_TEST_MATRIX.md` |

---

## 8. Outstanding Requirements & External Dependencies

- **Phase 2A–5B Engineering Scope:** Live connector domain bridges (`OrderService`, `LifecycleProjection`, `IncidentManager`, `FinancialRecovery` in Phase 2A), SLA engine/calendars/worker (Phase 2B), durable `event_inbox`/leased workers/automation engine (Phase 2C), real refund/cancellation execution & reconciliation (Phase 3A), S3 attachment upload/malware scan HTTP routes (Phase 3B), notification dispatch (Phase 3C), KB FTS/CSAT/reports (Phase 4A), optional AI read/draft assist (Phase 4B), Flutter/Admin wiring (Phase 5A), and PostgreSQL production DDL & `M01` row-locking tests (Phase 5B).
- **External Blockers (`DEP-01`..`DEP-11`) & Governance Decisions (`DEC-01`..`DEC-08`):** Documented in [SUPPORT_DEPENDENCY_BACKLOG.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_DEPENDENCY_BACKLOG.md); all missing backend contracts remain fail-closed (`401`/`403`/`503`).

---

## 9. Source Hash Integrity & Verification Outputs

- **Customer Support Regression (`./shopify/.venv/bin/python customer_support/run_support_regression.py`):** **31 passed in 0.48s** across `11` allowlisted modules (`18` Phase 1A + `13` Phase 1B).
- **Shopify Connector Regression (`./shopify/.venv/bin/python shopify/run_regression.py`):** **364 passed in 6.03s** across `27` allowlisted modules (baseline was `355` across `26` modules at `PRE_PHASE1B`, expanded externally by `9` tests in `shopify/test_final_stage.py` at `2026-12-16T09:44–09:48`).
- **Pyrefly Static Analysis (`pyrefly check customer_support`):** **0 errors** (`1` pre-existing warning in `sqlite_reference.py:226` + bundled typeshed 3.10+ stub notice).
- **Shopify Hash Integrity (`PRE_PHASE1B_MANIFEST.json`):** Checked all `110` Shopify `.py` source and test files from `PRE_PHASE1B`: **`108` exact matches** and **`2` externally modified files** (`shopify/connector/api_trail.py`, `shopify/run_regression.py` modified at `2026-12-16T09:44:24`, backed up in `shopify/final_stage_backups/20261216T041424579316Z/`, alongside new external files `final_release.py`, `final_live_read.py`, `test_final_stage.py`). Customer Support made **zero modifications** to `shopify/`; directly verified that Shopify safeguards remain active (`phase2b_orders.py`: `allow_test_writes=False`, `phase2b_shopify.py`: `allow_test_writes=False`, `shopify_adapter.py`: `test_mode=True`, `order_writer.py`: `test_mode=True`, `event_normalizer.py` & `operations.py`: `HT-TEST-`, `lifecycle_processor.py`: `allowed_orders`); **`0` runtime `.sqlite`/`.db` files** exist under `customer_support/`.

---

## 10. Phase 1B Acceptance Recommendation

**RECOMMEND ACCEPTANCE OF PHASE 1B.** Every Phase 1B functional rule, isolation boundary, post-review security/concurrency hardening item, SQLite reference constraint, API endpoint (`52` total), regression test (`31/31` support + `364/364` Shopify), static analysis check (`0` Pyrefly errors), and source hash audit (`108/110` unchanged + `2` verified external `09:44` updates to `api_trail.py` / `run_regression.py`, `0` support modifications to `shopify/`) passes cleanly. Do not proceed to **Phase 2A** until explicit authorization is granted.
