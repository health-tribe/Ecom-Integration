# Customer Support Module — Project Memory

## Current Verified Development Baseline
- **Workspace:** `/Users/nirmalapanchole/health-tribe-integrations` (not a Git repository).
- **Runtime Verified:** Python `3.9.6` (`shopify/.venv/bin/python`), FastAPI `0.128.8`, Pydantic `2.13.5`, httpx `0.28.1`, cryptography `51.0.1`.
- **Shopify API Version:** `2026-10`.
- **Verified Regression Suite (`shopify/run_regression.py`):**
  - *Phase 0 Inspection Snapshot:* **326 / 326 passed** in `4.38s` across `24` allowlisted modules (`test_phase2c.py` 23 + `test_phase2b_orders.py` 15 + `test_phase2b_inventory.py` 11 + `test_phase2a.py` 22 + 20 baseline modules 255).
  - *Latest Observed Phase 0B Snapshot (after external Phase 3A & Phase 4 connector additions):* **355 / 355 passed** in `4.92s` across `26` allowlisted modules (adding `test_phase3a.py` + `test_phase4.py`, plus `phase3a_recovery.py`, `phase4.py`, `phase4_recovery.py`, and opt-in `p4_schedule` / `p4_ledger_audit` tables; `51` HTTP endpoints unchanged).
- **HTTP Endpoints Implemented in Connector:** `51` total (`49` admin/integration routes across `40` OpenAPI path templates under `/api/v1/integration` + `2` webhook app routes: `GET /health`, `POST /webhooks/shopify`).
- **Observed SQLite Tables in Connector:** `23` tables at Phase 0 inspection (`webhook_events.db`, `live_operations.db`, `*.phase2a.sqlite3`, credential DB, `api_trail.db`), plus `2` opt-in Phase 4 tables (`p4_schedule`, `p4_ledger_audit`).
- **Customer Support Verified Test Suite (`customer_support/run_support_regression.py`):** **18 / 18 passed** in `0.27s` on Python `3.9.6` across `5` explicitly allowlisted modules (`test_domain_models.py` 4, `test_lifecycle_and_tickets.py` 4, `test_security_and_rbac.py` 4, `test_integrations_and_isolation.py` 3, `test_api_and_persistence.py` 3).
- **Pre-Phase 1A Snapshot:** `backups/phase1a_pre_20261215T175438Z/PRE_PHASE1A_MANIFEST.json` (`15` doc files + `110` Shopify `.py` hashes).

## Architecture & Technical Constraints
1. **Python 3.9 Compatibility:** All standalone connector and support code must run on Python 3.9 (`Optional[...]`, `List[...]`, `Dict[...]`, `FrozenSet[...]`; no PEP 604 `X | Y` runtime union syntax).
2. **Package Isolation:** Support will live in `customer_support/` as a sibling of `shopify/` (never inside `shopify/connector/`), supporting commerce, payments, rewards, wallet, challenges, diagnostics, devices, food safety, account, and general complaints. Tickets **must not** require `order_id`.
3. **Authoritative Boundaries:**
   - Health Tribe canonical backend owns customers, partners, SKUs, warehouses, orders, payments, wallets, real customer refunds, and settlements.
   - `shopify/` connector owns provider translation, idempotency ledger (`OperationLedger`), order route pinning (`p2_order_route`), webhook durable inbox (`webhook_events`), normalized lifecycle projections (`lifecycle_projection`), technical/ops incidents (`integration_incidents`), and sanitized API trail (`api_transaction_trail`).
   - `customer_support/` owns the `support` PostgreSQL schema (`37` reconciled logical tables) and never duplicates authoritative order, inventory, payment, refund, or wallet state.
4. **Production Guards Active:** `OrderService(allow_test_writes=False)`, `ShopifyOrderWriter(test_mode=True)`, `ShopifyEventNormalizer` (`HT-TEST-` + `test=True`), and `LifecycleProcessor` (`allowed_orders` allowlist) remain enforced.
5. **No Existing Migrations or PG Adapters:** All current DBs in this workspace are local SQLite reference stores. PostgreSQL `support` schema migrations will be generated in Phase 1A after backend FK verification.

## Key Decisions & Findings (Phase 0 + Phase 0B Reconciliation)
1. **V4.0 Baseline & Table Count Reconciliation:**
   - V4.0 Section 1 cited historical `303` tests and `43/51` APIs; verified Phase 0 baseline is `326` tests and `51/51` APIs.
   - V4.0 Section 5 states *"38 proposed logical tables"* while enumerating **37** distinct tables across Groups A–E (`9+7+7+8+6`). Phase 0B reconciles Phase 0's 11-table sketch into all **37 enumerated V4.0 tables** without collapsing constraints or history, using `ticket_entity_links` (`INTEGRATION_INCIDENT`, `OPERATION_RECOVERY`) for incident correlation.
2. **Reuse `OrderService` & Financial Authority Separation:** Support calls `OrderService.route`/`read`/`actions`/`action`, never raw `ShopifyAdapter`. Health Tribe Payments owns real customer refunds; `shopify/` performs controlled mirroring (`CANCEL`/`RETURN`/`REFUND` mirror) with no double-refunds. Partner settlement recovery is decoupled from customer refund completion.
3. **Payload-Bound Approvals & `UNCERTAIN` Safety:** Every resolution action carries deterministic `command_key` and `payload_hash`; `action_approvals` enforces maker-checker (`reviewer_id != proposed_by`) and invalidates on order/payload drift. `UNCERTAIN` and `CANCELLATION_SUBMITTED` trigger read-only reconciliation, never blind mutation retries.
4. **Separate Support Audit from `api_transaction_trail`:** `api_transaction_trail` has a 100 MiB quota, drops records on overflow, redacts PII/free text, and expires in 30d/90d. Support uses its own append-only `support.audit_log`.
5. **Dual Deduplication & Continuous Safety SLAs:** `event_inbox` deduplicates `(source, source_event_id)`, while `tickets.source_event_key` & active-issue checks prevent duplicate tickets for the same complaint. Four independent SLA timers (`FIRST_RESPONSE`, `PARTNER_ACK`, `RESOLUTION`, `CUSTOMER_UPDATE`) run with `P0` safety on a continuous 24x7 clock and partner delays never auto-pause customer timers.
6. **Flutter (`F01`–`F27`) & AI Guardrails:** Preserves existing Flutter designs; 27 screens and 25 functional rules (`INT`/`ROU`/`SEC`/`STA`/`ACT`/`AUT`/`SLA`) traced end-to-end. AI remains optional and read/draft-only.
7. **Permission & External Blockers:** `CUSTOMER_CARE` remains read-only on `shopify/connector/admin_api.py` `/incidents` (`DEC-04`). Canonical backend providers (`DEP-01`..`DEP-11`) and commercial/SLA policy values (`DEC-01`..`DEC-08`) remain external blockers/decisions and must fail closed.

## Completed Work
- **Phase 0 (Source Inspection):** [SUPPORT_SOURCE_INSPECTION.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_SOURCE_INSPECTION.md)
- **Phase 0B (Architecture Reconciliation against V4.0):**
  - [SUPPORT_ARCHITECTURE_RECONCILIATION.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_ARCHITECTURE_RECONCILIATION.md)
  - [SUPPORT_DATABASE_DESIGN.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_DATABASE_DESIGN.md)
  - [SUPPORT_DOMAIN_CONTRACTS.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_DOMAIN_CONTRACTS.md)
  - [SUPPORT_EVENT_AUTOMATION_DESIGN.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_EVENT_AUTOMATION_DESIGN.md)
  - [SUPPORT_SLA_DESIGN.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_SLA_DESIGN.md)
  - [SUPPORT_RBAC_MATRIX.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_RBAC_MATRIX.md)
  - [SUPPORT_API_REGISTRY.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_API_REGISTRY.md)
  - [SUPPORT_FUNCTIONAL_TRACEABILITY.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_FUNCTIONAL_TRACEABILITY.md)
  - [SUPPORT_IMPLEMENTATION_PLAN.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_IMPLEMENTATION_PLAN.md)
  - [SUPPORT_DEPENDENCY_BACKLOG.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_DEPENDENCY_BACKLOG.md)
  - [SUPPORT_TEST_MATRIX.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_TEST_MATRIX.md)
  - [SUPPORT_CONTRACT_MATRIX.json](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_CONTRACT_MATRIX.json)
  - [SUPPORT_MEMORY.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/SUPPORT_MEMORY.md) (module root; consolidated from `docs/support/`)

- **Phase 1A (Foundation — Implemented, Python 3.9.6):**
  - Package & Docs: [__init__.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/__init__.py), [README.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/README.md), [run_support_regression.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/run_support_regression.py)
  - Domain: [enums.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/enums.py), [errors.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/errors.py), [models.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/models.py), [lifecycle.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/lifecycle.py), [service.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/domain/tickets/service.py)
  - Middleware: [authorization.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/middleware/authorization.py), [audit.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/middleware/audit.py)
  - Integrations & Test-Only Reference Adapters: [contracts.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/integrations/contracts.py), [reference_adapters.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/integrations/reference_adapters.py)
  - Persistence (SQLite Test Reference Only): [repositories.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/repositories.py), [sqlite_reference.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/persistence/sqlite_reference.py)
  - API: [schemas.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/schemas.py), [router.py](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/api/router.py)
  - Tests (`18/18` passed): `customer_support/tests/test_domain_models.py`, `test_lifecycle_and_tickets.py`, `test_security_and_rbac.py`, `test_integrations_and_isolation.py`, `test_api_and_persistence.py`
  - **Phase 1A Implementation Decisions / Deferrals:** Production PostgreSQL DDL migrations deferred per Phase 1A safety restriction (reference SQLite test repository used in isolation); reference adapters explicitly require `allow_test_reference=True`, forbid staging/production envs, and fail `reject_test_reference_adapter` in production; `FailClosed*` stubs enforce `503` for unavailable canonical Health Tribe backend dependencies (`DEP-01`..`DEP-11`).
  - **Phase 1A Verification Corrections:** Confirmed all `9` IDE diagnostics were Pyrefly `[missing-import]` errors caused by the IDE defaulting to system `/usr/bin/python3` (`Python 3.9.6` without `pytest`/`fastapi`/`pydantic`) rather than `shopify/.venv/bin/python` (`Python 3.9.6` with those packages; `pyrefly check --python-interpreter-path ./shopify/.venv/bin/python --python-version 3.9 customer_support` reports `0 errors`). Hardened partner-scope isolation in `authorization.py` (`filter_visible_messages`) and `service.py` (`list_admin_tickets`, `transition_ticket`, `propose_resolution_intent`, `list_audit_log`, `list_status_history`), and removed unused imports / assignment typo (`ResolutionIntent_copy`).

## Next Authorized Phase
- **Stopped after Phase 1A.** Do **not** begin Phase 1B (categories CRUD, queues, routing rules, partner cases, assignments, relationships, participants) without explicit user approval.
