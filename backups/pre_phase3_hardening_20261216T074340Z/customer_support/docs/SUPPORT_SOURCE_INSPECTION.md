# Customer Support & Resolution Module — Phase 0: Source Inspection & Architecture Discovery

**Inspection Date:** 2026-12-15  
**Workspace:** `/Users/nirmalapanchole/health-tribe-integrations`  
**Mode:** Read-only architecture discovery (no code, schema, test, live API, AWS, or financial modifications)  
**Verified Runtime:** Python `3.9.6` (`shopify/.venv/bin/python`), FastAPI `0.128.8`, Pydantic `2.13.5`, httpx `0.28.1`, cryptography `51.0.1`  
**Shopify API Version:** `2026-10`

---

## 1. Actual Implementation Inventory

### 1.1 Repository & Documentation Structure
- `Handover/` — Backend handover & operational docs:
  - `Handover/BACKEND_HANDOVER.md` — Scope, authority boundaries, composition order, inventory/orders/events handover.
  - `Handover/API_AND_ADMIN.md` — Reviewed Phase 1 admin & webhook API contract + Resolution Centre expectations.
  - `Handover/API_TRAIL.md` — `connector/api_trail.py` design, sanitization rules, SQLite limits, and PostgreSQL/S3 production proposal.
  - `Handover/TEST_AND_RELEASE.md` — Verification baseline, E2E test plan (`E01`–`E18`), deployment gates.
  - `Handover/Health_Tribe_Shopify_Technical_Handover_v1.0.docx` — Binary technical handover document (unparsed binary).
- `shopify/` — Standalone Shopify integration connector, reference local adapters, phase documentation, backups, and test suite:
  - `shopify/phase2a_docs/`, `shopify/phase2b_docs/`, `shopify/phase2c_docs/` — Phase `API_REGISTRY.md`, `DATABASE_CONTRACTS.md`, `FUNCTIONAL_RULES.md`, `IMPLEMENTATION_STATUS.md`, `KNOWN_LIMITATIONS.md`, `PROJECT_MEMORY.md`, `TEST_REPORT.md`, `CHANGELOG.md`, `LOCAL_REGRESSION_OUTPUT.txt`, `LOCAL_SANITISED_HTTP_FIXTURES.json`, `OPENAPI_ADMIN.json`.
  - `shopify/FINAL_CONNECTOR_AUDIT.txt` — Pre-Phase-2 symbol & test inventory audit.
  - `shopify/FINAL_IMPLEMENTATION_REVIEW.txt` — Early source concatenation snapshot (5,237 lines; predates Phase 2A/2B/2C additions).
  - `shopify/phase2a_backups/`, `shopify/phase2b_backups/`, `shopify/phase2c_backups/`, `shopify/api_trail_backup_wrvv_cwf/`, `shopify/.hardening_backup_c7z7tbqc/` — Point-in-time backup snapshots.
  - `shopify/HT-TEST-*.attempted`, `shopify/test_*_result.json` — Historical local/dummy-store execution artifacts.
  - `shopify/live_operations.db`, `shopify/webhook_events.db` (+ `-shm`/`-wal`) — Local SQLite files.
  - `shopify_validated_20261215.tar.gz` — Packaged archive at workspace root.

### 1.2 Active Connector Source Files (`shopify/`)

| File Path | Key Symbols | Responsibility |
|---|---|---|
| `shopify/connector/__init__.py` | *(empty)* | Package marker. |
| `shopify/connector/integration_contracts.py` | `SUPPORTED_PROVIDERS` (`SHOPIFY`, `UNIWARE`), `PartnerIdentity`, `IntegrationConnection`, `RegistrationRequest`, `PartnerRepository`, `ConnectionRepository`, `CommerceProvider`, `RegistrationService`, `IntegrationRouter`, `GuardedProvider`, `IntegrationContractError` | Provider-agnostic partner/connection contracts, store validation, guarded order-dispatch routing. |
| `shopify/connector/admin_api.py` | `AdminPrincipal`, `RegistrationBody`, `ActionBody`, `RetryBody`, `deny_access`, `create_admin_router` | FastAPI admin router (`/api/v1/integration`), role & partner RBAC (`authorize`), OAuth start/callback, connection verification, incident endpoints, mounts optional Phase 2A/2B/2C routers. |
| `shopify/connector/merchant_auth.py` | `MerchantAuthError`, `valid_shop`, `digest`, `scope_set`, `MerchantCredentialStore`, `MerchantOAuth`, `MerchantOfflineAuth` | Encrypted SQLite credential storage (`Fernet`), OAuth invite/start/callback with 900s session nonces, offline token refresh (`expires_at`, `refresh_expires_at`). |
| `shopify/connector/client.py` | `ShopifyError`, `AuthenticationError`, `APIError`, `ReadRetriesExhausted`, `UncertainWriteError`, `ClientCredentialsAuth`, `ShopifyClient` | Shopify GraphQL HTTP client (`api_version="2026-10"`), read retries (3 attempts, 401/429/5xx/THROTTLED), **no retry on mutations** (raises `UncertainWriteError`), optional `TrailTransport`. |
| `shopify/connector/commerce.py` | `ShopifyCommerce` | Read queries: `get_shop`, `get_catalogue_page`, `get_inventory`, `get_order`, `get_shipments`, `get_returns`. |
| `shopify/connector/shopify_adapter.py` | `ShopifyAdapter` | Implements `CommerceProvider` (10 methods + `close`) wrapping `ShopifyCommerce`, `ProtectedWriteExecutor`, `ShopifyOrderWriter`, `ShopifyCancellation`, `ShopifyAfterSales`, optional `FinancialRecovery` context propagation, `historical=True` support for `DRAINING` connections (blocks `create_order`). |
| `shopify/connector/order_writer.py` | `ORDER_CREATE`, `ShopifyOrderWriter` | Test-mode guarded `orderCreate` mutation (`test_mode=True`, `order.test is True`, `Health Tribe Test` transactions, `sendReceipt=False`, `sendFulfillmentReceipt=False`). |
| `shopify/connector/cancellation.py` | `ORDER_CANCEL`, `ShopifyCancellation` | `orderCancel` mutation (`notifyCustomer=false`, `UNFULFILLED` check, test order & `sourceIdentifier` match, returns `CANCELLATION_SUBMITTED` or `ALREADY_CANCELLED`) + `verify_cancellation`. |
| `shopify/connector/after_sales.py` | `REFUND_CREATE`, `RETURN_CREATE`, `ShopifyAfterSales` | `refundCreate` (`@idempotent`, `INR`, `NO_RESTOCK`, `notify=False`, `Health Tribe Test` gateway) and `returnCreate` (`DELIVERED` returnable fulfillments, `notifyCustomer=False`, `returnReason="DEFECTIVE"`). |
| `shopify/connector/operations.py` | `OperationConflict`, `OperationLedger` | SQLite idempotency ledger (`operations`) with SHA-256 payload fingerprinting, `IN_PROGRESS` claim, `SUCCEEDED`/`UNCERTAIN`/`REJECTED` transitions, optional `operation_recovery` registration. |
| `shopify/connector/write_executor.py` | `WriteOutcomeUncertain`, `ProtectedWriteExecutor` | Claims operation in `OperationLedger`, executes GraphQL mutation once under `trace_context`, transitions to `SUCCEEDED` or `UNCERTAIN` on any error/cancellation. |
| `shopify/connector/reconciliation.py` | `FIND_ORDER`, `ShopifyReconciliation` | Read-only `orders(query: "source_identifier:<ref>")` verification returning `MATCH_FOUND`, `NOT_FOUND`, `MULTIPLE_MATCHES`, `INCOMPLETE_SEARCH`, `UNSAFE_ORDER`, or `FINANCIAL_MISMATCH` (`retry_allowed=False`). |
| `shopify/connector/financial_recovery.py` | `RecoveryError`, `CLASSIFICATION`, `FinancialRecovery` | Tracks `operation_recovery` for `CREATE_ORDER`/`CANCEL_ORDER`/`CREATE_REFUND`/`CREATE_RETURN`, creates `OPERATION` incidents for `UNCERTAIN` operations, runs `inspect_order_creation` & `verify_cancellation` and saves `evidence`. |
| `shopify/connector/incidents.py` | `IncidentError`, `CLASSIFICATION`, `IncidentManager` | SQLite incident store (`integration_incidents`) & immutable audit trail (`integration_incident_actions`), workflow `OPEN -> ASSIGNED -> IN_PROGRESS -> RESOLVED` / `REOPEN`. |
| `shopify/connector/incident_sync.py` | `TOPIC_CLASSIFICATION`, `IncidentSynchronizer` | Scans `webhook_events` (`DEAD_LETTER`, `RECONCILE`), creates or reopens (`RECURRENCE_DETECTED`) `WEBHOOK` incidents. |
| `shopify/connector/incident_recovery.py` | `IncidentRecovery` | Role-gated (`OPERATIONS_ADMIN`, `TECHNICAL_ADMIN`, `SUPER_ADMIN`) retry of assigned `IN_PROGRESS` `SHOPIFY` `WEBHOOK` `DEAD_LETTER` incidents (excludes `RECONCILE` & `inventory_levels/update`). |
| `shopify/connector/event_hydration.py` | `RESOURCE_TYPES`, `RESOURCE_FIELDS`, `EventHydrationError`, `ShopifyEventHydrator` | Fetches authoritative GraphQL `node(id)` state for 7 lifecycle webhook topics (`Order`, `Fulfillment`, `FulfillmentEvent`, `Refund`, `Return`). |
| `shopify/connector/event_normalizer.py` | `ORDER_FINANCIAL_STATUS`, `SHIPMENT_STATUS`, `EventNormalizationError`, `ShopifyEventNormalizer` | Normalizes hydrated payloads into `schema_version=1` envelopes (`ORDER_SNAPSHOT`, `SHIPMENT_SNAPSHOT`, `DELIVERY_MILESTONE`, `REFUND_SNAPSHOT`, `RETURN_SNAPSHOT`). Enforces `HT-TEST-` order references. |
| `shopify/connector/lifecycle_projection.py` | `ProjectionError`, `EVENT_TYPES`, `LifecycleProjection` | Idempotent event deduplication (`lifecycle_events`) and monotonic-timestamp projection (`lifecycle_projection`) returning `APPLIED`, `DUPLICATE`, `STALE`, `UNCHANGED`, or `RECONCILE`. |
| `shopify/connector/lifecycle_processor.py` | `LifecycleProcessor` | Polls `webhook_events`, verifies `allowed_orders` test ownership, resolves `FulfillmentEvent` parents by scanning `allowed_orders`, hydrates, normalizes, projects, and ACKs (`PROCESSED`/`RECONCILE`). |
| `shopify/connector/event_worker.py` | `WorkerAlreadyRunning`, `RetryQueue`, `LocalWorkerLock`, `AutomaticLifecycleWorker` | Single-host `fcntl.flock` polling worker (`poll_seconds=5`), exponential backoff `RetryQueue` (`MAX_ATTEMPTS=5`, `BASE_DELAY=5`, `MAX_DELAY=300`), runs lifecycle + inventory processors + `IncidentSynchronizer` + optional `FinancialRecovery.sync_incidents`. |
| `shopify/connector/api_trail.py` | `LocalTrail`, `TrailTransport`, `TrailMiddleware`, `trace_context`, `sanitize`, `payload`, `outcome` | Allowlist-sanitized GZIP SQLite API transaction trail (`100 MiB` logical quota, 30d success / 90d failure TTL), ASGI middleware for `/webhooks/shopify`, `/api/v1/integration/partners/`, `/api/v1/integration/oauth/`. |
| `shopify/connector/phase2a.py` | `Conflict`, `Missing`, `Snapshot`, `LifecycleRepository`, `MasterData`, `ReadProvider`, `CatalogueMappingRepository`, `Phase2AService` | Provider-independent connection lifecycle (`VERIFY`/`ACTIVATE`/`DEACTIVATE`/`SWITCH`), paginated catalogue sync jobs, locations, SKU & warehouse mapping CRUD. |
| `shopify/connector/phase2a_api.py` | `create_phase2a_router`, Pydantic schemas | 16 HTTP endpoints for connections, catalogue sync, locations, SKU mappings, warehouse mappings. |
| `shopify/connector/phase2a_local.py` | `SCHEMA`, `LocalPhase2ARepository` | SQLite reference implementation (`*.phase2a.sqlite3`) of `LifecycleRepository` + `CatalogueMappingRepository` + append-only `p2_audit`. |
| `shopify/connector/phase2a_shopify.py` | `ShopifyReadProvider`, `gid`, `variant`, `location`, `page` | Read-only Shopify GraphQL adapter for onboarding verification, catalogue pages, locations, and inventory evidence (`inventory()`). |
| `shopify/connector/phase2b_inventory.py` | `MODES`, `InventoryEvidence`, `InventoryRepository`, `InventoryService` | Provider-neutral inventory policy (`CENTRAL`, `LOCATION_SPECIFIC`, `AGGREGATED`, `MANUAL`) and TTL-aware availability observation/refresh. |
| `shopify/connector/phase2b_orders.py` | `ApprovedLine`, `ApprovedOrder`, `ApprovedAction`, `OrderSource`, `OrderRepository`, `OrderProvider`, `OrderService` | Provider-neutral order dispatch (`allow_test_writes=False` default), pinned route reads (`status`, `shipments`, `returns`), and approved after-sales (`CANCEL`, `REFUND`, `RETURN`). |
| `shopify/connector/phase2b_api.py` | `create_inventory_router`, `create_order_router`, Pydantic schemas | 5 inventory routes + 9 order/after-sales routes (14 routes total). |
| `shopify/connector/phase2b_local.py` | `LocalPhase2BRepository` | Extends `LocalPhase2ARepository` with `p2_inventory_policy`, `p2_inventory_observation`, `p2_order_route`, `p2_order_action`. |
| `shopify/connector/phase2b_shopify.py` | `ShopifyOrderProvider` | Translates `OrderProvider` calls to `ShopifyAdapter`/`ShopifyCommerce` (`supports_location_routing=False`, `refund=False` on cancel). |
| `shopify/connector/phase2c.py` | `Window`, `MonitoringRepository`, `MonitoringUnavailable`, `MonitoringService` | Provider-independent Transaction Explorer & Dashboard service with fail-closed `AUDIT`/`ACCESS_ATTEMPT` logging. |
| `shopify/connector/phase2c_api.py` | `create_monitoring_router`, Pydantic views | 8 read-only monitoring & dashboard GET routes. |
| `shopify/connector/phase2c_local.py` | `readonly`, `LocalMonitoringRepository` | Read-only SQLite monitoring implementation (`?mode=ro`, `query_only=ON`). |
| `shopify/webhook_receiver.py` | `MAX_BODY_SIZE` (5 MiB), `create_app`, `build_live_app` | Separate FastAPI app (`GET /health`, `POST /webhooks/shopify`) with raw-body HMAC verification, static `allowed_shops` check, and SQLite durable inbox. |
| `shopify/inventory_event_processor.py` | `TOPIC`, `normalize`, `process` | Standalone & worker-invoked processor for `inventory_levels/update` into `inventory_projection` and `processed_events`. |
| `shopify/run_lifecycle_processor.py` | `ALLOWED_ORDERS`, `main` | Manual CLI runner for `LifecycleProcessor` with hardcoded dummy order allowlist. |
| `shopify/shopify_config.py` | `SHOP`, `API_VERSION` (`2026-10`), `get_credentials` | Reads Shopify credentials from macOS Keychain (`security find-generic-password`). |
| `shopify/setup_credentials.py` | *(script)* | Stores Shopify credentials in macOS Keychain. |
| `shopify/run_regression.py` | `SAFE_TESTS` (24 modules) | Explicit allowlist pytest runner (`326 passed` in Python `3.9.6`). |

---

## 2. Existing API Inventory (51 HTTP Endpoints Total)

### 2.1 Admin & Integration Router (`shopify/connector/admin_api.py`, `phase2a_api.py`, `phase2b_api.py`, `phase2c_api.py`)
Base prefix: `/api/v1/integration` (`49` routes across `40` path templates).  
Authentication: `Depends(admin_dependency)` (defaults to `deny_access` returning `401`) producing `AdminPrincipal(actor_id, role, partner_ids)`, except OAuth browser endpoints (`/oauth/shopify/start`, `/oauth/shopify/callback`).  
Partner isolation: `authorize(principal, partner_id, allowed_roles)` requires `principal.actor_id != "SYSTEM"`, `principal.role in allowed_roles`, and `partner_id in principal.partner_ids` (`403` otherwise).

**Role Groups Observed in Code:**
- `readers`: `CUSTOMER_CARE`, `OPERATIONS_ADMIN`, `FINANCE_ADMIN`, `TECHNICAL_ADMIN`, `SUPER_ADMIN`
- `operators`: `OPERATIONS_ADMIN`, `TECHNICAL_ADMIN`, `SUPER_ADMIN`
- `tech` (Phase 2C monitoring): `TECHNICAL_ADMIN`, `SUPER_ADMIN`
- `ops` (Phase 2C dashboards): `TECHNICAL_ADMIN`, `SUPER_ADMIN`, `OPERATIONS_ADMIN`, `FINANCE_ADMIN`
- Incident actions (`admin_api.py`): `operators | {"FINANCE_ADMIN"}` (plus `FINANCE` team restricted to `FINANCE_ADMIN`/`SUPER_ADMIN`; non-`SUPER_ADMIN` restricted to `assigned_to == actor_id` for non-`ASSIGN` actions).
- Refunds (`phase2b_api.py`): `{"FINANCE_ADMIN", "SUPER_ADMIN"}`.

#### Phase 1 Admin & OAuth Routes (11 endpoints)
| Method | Path (under `/api/v1/integration`) | Auth / Allowed Roles | Source |
|---|---|---|---|
| `POST` | `/partners/{partner_id}/integrations` | `AdminPrincipal` (`operators`) | `admin_api.py` |
| `POST` | `/partners/{partner_id}/integrations/{connection_id}/authorize` | `AdminPrincipal` (`operators`) | `admin_api.py` |
| `GET` | `/oauth/shopify/start` | Unauthenticated invite `ticket` query (900s one-use nonce) | `admin_api.py` |
| `GET` | `/oauth/shopify/callback` | Shopify query HMAC + `ht_shopify_state` cookie + 900s session nonce | `admin_api.py` |
| `GET` | `/partners/{partner_id}/integrations/{connection_id}/status` | `AdminPrincipal` (`readers`) | `admin_api.py` |
| `POST` | `/partners/{partner_id}/integrations/{connection_id}/verify` | `AdminPrincipal` (`operators`) | `admin_api.py` |
| `GET` | `/partners/{partner_id}/incidents` | `AdminPrincipal` (`readers`) | `admin_api.py` |
| `GET` | `/partners/{partner_id}/incidents/{incident_id}` | `AdminPrincipal` (`readers`) | `admin_api.py` |
| `GET` | `/partners/{partner_id}/incidents/{incident_id}/history` | `AdminPrincipal` (`readers`) | `admin_api.py` |
| `POST` | `/partners/{partner_id}/incidents/{incident_id}/actions` | `AdminPrincipal` (`operators \| FINANCE_ADMIN` + team/assignee checks) | `admin_api.py` |
| `POST` | `/partners/{partner_id}/incidents/{incident_id}/retry` | `AdminPrincipal` (`operators`; `FINANCE` team requires `SUPER_ADMIN`) | `admin_api.py` |

#### Phase 2A Connection Lifecycle, Catalogue & Mapping Routes (16 endpoints, `phase2a_api.py`)
| Method | Path (under `/api/v1/integration/partners/{partner_id}/integrations`) | Auth / Allowed Roles |
|---|---|---|
| `GET` | `` | `AdminPrincipal` (`readers`) |
| `POST` | `/{connection_id}/activate` | `AdminPrincipal` (`operators`) |
| `POST` | `/{connection_id}/deactivate` | `AdminPrincipal` (`operators`) |
| `POST` | `/{connection_id}/switch` | `AdminPrincipal` (`operators`) |
| `POST` | `/{connection_id}/catalogue/sync` | `AdminPrincipal` (`operators`) |
| `GET` | `/{connection_id}/catalogue/sync/{job_id}` | `AdminPrincipal` (`readers`) |
| `GET` | `/{connection_id}/catalogue` | `AdminPrincipal` (`readers`) |
| `GET` | `/{connection_id}/locations` | `AdminPrincipal` (`readers`) |
| `GET` | `/{connection_id}/sku-mappings` | `AdminPrincipal` (`readers`) |
| `POST` | `/{connection_id}/sku-mappings` | `AdminPrincipal` (`operators`) |
| `PUT` | `/{connection_id}/sku-mappings/{mapping_id}` | `AdminPrincipal` (`operators`) |
| `DELETE` | `/{connection_id}/sku-mappings/{mapping_id}` | `AdminPrincipal` (`operators`) |
| `GET` | `/{connection_id}/warehouse-mappings` | `AdminPrincipal` (`readers`) |
| `POST` | `/{connection_id}/warehouse-mappings` | `AdminPrincipal` (`operators`) |
| `PUT` | `/{connection_id}/warehouse-mappings/{mapping_id}` | `AdminPrincipal` (`operators`) |
| `DELETE` | `/{connection_id}/warehouse-mappings/{mapping_id}` | `AdminPrincipal` (`operators`) |

#### Phase 2B Inventory & Order Routes (14 endpoints, `phase2b_api.py`)
| Method | Path (under `/api/v1/integration/partners/{partner_id}`) | Auth / Allowed Roles |
|---|---|---|
| `GET` | `/integrations/{connection_id}/inventory/configuration` | `AdminPrincipal` (`readers`) |
| `PUT` | `/integrations/{connection_id}/inventory/configuration` | `AdminPrincipal` (`operators`) |
| `GET` | `/integrations/{connection_id}/inventory/skus/{sku_id}` | `AdminPrincipal` (`readers`) |
| `POST` | `/integrations/{connection_id}/inventory/skus/{sku_id}/refresh` | `AdminPrincipal` (`operators`) |
| `POST` | `/integrations/{connection_id}/inventory/refresh` | `AdminPrincipal` (`operators`) |
| `POST` | `/orders/{order_id}/dispatch` | `AdminPrincipal` (`operators`) |
| `GET` | `/orders/{order_id}/route` | `AdminPrincipal` (`readers`) |
| `GET` | `/orders/{order_id}/status` | `AdminPrincipal` (`readers`) |
| `GET` | `/orders/{order_id}/shipments` | `AdminPrincipal` (`readers`) |
| `GET` | `/orders/{order_id}/returns` | `AdminPrincipal` (`readers`) |
| `POST` | `/orders/{order_id}/cancel` | `AdminPrincipal` (`operators`) |
| `POST` | `/orders/{order_id}/refunds` | `AdminPrincipal` (`FINANCE_ADMIN`, `SUPER_ADMIN`) |
| `POST` | `/orders/{order_id}/returns` | `AdminPrincipal` (`operators`) |
| `GET` | `/orders/{order_id}/actions` | `AdminPrincipal` (`readers`) |

#### Phase 2C Monitoring & Dashboard Routes (8 endpoints, `phase2c_api.py`)
| Method | Path (under `/api/v1/integration/partners/{partner_id}/monitoring`) | Auth / Allowed Roles |
|---|---|---|
| `GET` | `/transactions` | `AdminPrincipal` (`tech`) |
| `GET` | `/transactions/failures` | `AdminPrincipal` (`tech`) |
| `GET` | `/transactions/export` | `AdminPrincipal` (`tech`) |
| `GET` | `/transactions/{transaction_id}` | `AdminPrincipal` (`tech`) |
| `GET` | `/correlations/{correlation_id}` | `AdminPrincipal` (`tech`) |
| `GET` | `/dashboard/overview` | `AdminPrincipal` (`ops`) |
| `GET` | `/dashboard/operations` | `AdminPrincipal` (`ops`) |
| `GET` | `/dashboard/exceptions` | `AdminPrincipal` (`ops`) |

### 2.2 Separate Webhook FastAPI App (`shopify/webhook_receiver.py`) — 2 endpoints
| Method | Path | Auth / Verification |
|---|---|---|
| `GET` | `/health` | Unauthenticated liveness probe (`{"status": "healthy"}`) |
| `POST` | `/webhooks/shopify` | `X-Shopify-Hmac-Sha256` raw-body HMAC verification (<=5 MiB), static `allowed_shops` check (`X-Shopify-Shop-Domain`), required `X-Shopify-Webhook-Id` & `X-Shopify-Topic` |

---

## 3. Existing Database Table Inventory & Relationships

**Migration Status:** No SQL migration scripts or Alembic migrations exist in this repository. All local SQLite tables are created idempotently at runtime via `CREATE TABLE IF NOT EXISTS` (and column checks via `PRAGMA table_info`). No PostgreSQL schemas exist in this repo (only proposals in `phase2a_docs/DATABASE_CONTRACTS.md`, `phase2b_docs/DATABASE_CONTRACTS.md`, `phase2c_docs/DATABASE_CONTRACTS.md`).

### 3.1 SQLite Tables Observed Across Connector Stores

#### A. Webhook, Projection & Incident Store (`webhook_events.db` in live/local; shared `db_path` in worker/incidents)
1. `webhook_events` (`webhook_receiver.py`, extended by `RetryQueue` in `event_worker.py`)
   - Columns: `id` PK AUTOINCREMENT, `shop_domain`, `webhook_id`, `event_id`, `topic`, `api_version`, `triggered_at`, `received_at`, `payload` BLOB, `status` (`PENDING`/`PROCESSED`/`RECONCILE`/`DUPLICATE`/`STALE`/`FAILED`/`DEAD_LETTER`), `attempts`, plus dynamically added `next_attempt_at` REAL, `last_error` TEXT.
   - Unique: `(shop_domain, webhook_id)`.
   - *Note:* In the on-disk `shopify/webhook_events.db` inspected read-only, `next_attempt_at` and `last_error` were not yet added because `RetryQueue` alters the table on instantiation.
2. `inventory_projection` (`inventory_event_processor.py`)
   - Columns: `provider`, `external_store_id`, `external_inventory_item_id`, `external_location_id`, `available_quantity`, `source_updated_at`, `source_event_id`.
   - PK: `(provider, external_store_id, external_inventory_item_id, external_location_id)`.
3. `processed_events` (`inventory_event_processor.py`)
   - Columns: `shop_domain`, `topic`, `event_id`.
   - PK: `(shop_domain, topic, event_id)`.
4. `lifecycle_events` (`lifecycle_projection.py`)
   - Columns: `provider`, `partner_id`, `store_id`, `source_topic`, `event_id`, `event_type`, `resource_id`, `status`, `payload`.
   - PK: `(provider, partner_id, store_id, source_topic, event_id)`.
5. `lifecycle_projection` (`lifecycle_projection.py`)
   - Columns: `provider`, `partner_id`, `store_id`, `event_type`, `resource_id`, `order_id`, `order_reference`, `shipment_id`, `source_updated_at`, `data` JSON.
   - PK: `(provider, partner_id, store_id, event_type, resource_id)`.
6. `integration_incidents` (`incidents.py`)
   - Columns: `id` PK, `provider`, `partner_id`, `store_id`, `source_type` (`WEBHOOK`|`OPERATION`), `source_id`, `incident_type`, `severity`, `responsible_team`, `status` (`OPEN`|`ASSIGNED`|`IN_PROGRESS`|`RESOLVED`), `assigned_to`, `order_reference`, `error_code`, `created_at`, `updated_at`, `resolved_at`, `resolution_note`.
   - Unique: `(provider, partner_id, store_id, source_type, source_id, incident_type)`.
   - Index: `idx_incident_status(status, severity, responsible_team)`.
7. `integration_incident_actions` (`incidents.py`)
   - Columns: `id` PK AUTOINCREMENT, `incident_id` FK -> `integration_incidents(id)`, `actor_id`, `action`, `previous_status`, `new_status`, `remarks`, `created_at`.
   - Append-only triggers: `prevent_incident_action_update`, `prevent_incident_action_delete`.

#### B. Operations & Recovery Store (`live_operations.db` / `operation_db`)
8. `operations` (`operations.py`)
   - Columns: `partner_id`, `provider`, `operation_id`, `operation_type`, `payload_hash`, `status` (`IN_PROGRESS`|`SUCCEEDED`|`UNCERTAIN`|`REJECTED`), `external_id`, `created_at`, `updated_at`.
   - PK: `(partner_id, provider, operation_id)`.
9. `operation_recovery` (`financial_recovery.py`)
   - Columns: `partner_id`, `provider`, `operation_id`, `store_id`, `operation_type`, `order_reference`, `external_order_id`, `external_resource_id`, `expected_amount`, `expected_currency`, `recovery_status` (`REGISTERED`|`MATCH_FOUND`|`NOT_FOUND`|`MANUAL_REVIEW`|`CANCELLATION_PENDING`|`CANCELLATION_VERIFIED`), `evidence` JSON, `updated_at`.
   - PK & FK: `(partner_id, provider, operation_id)` -> `operations(partner_id, provider, operation_id)`.

#### C. Phase 2A / 2B Reference Commerce Store (`*.phase2a.sqlite3`)
10. `p2_connections` (`phase2a_local.py`) — `id` PK, `partner`, `provider`, `store`, `status`, `credential`, `revision`, `generation`, `evidence`. Unique `(provider, store)`; partial unique index `p2_one_active(partner) WHERE status='ACTIVE'`.
11. `p2_claims` (`phase2a_local.py`) — `id` PK, `connection` FK -> `p2_connections(id)`, `generation`.
12. `p2_audit` (`phase2a_local.py`) — `id` PK, `partner`, `connection`, `actor`, `action`, `before_json`, `after_json`, `at`. Append-only triggers (`p2_audit_no_update`, `p2_audit_no_delete`).
13. `p2_jobs` (`phase2a_local.py`) — `id` PK, `connection` FK -> `p2_connections(id)`, `mode`, `status`, `cursor`, `since`, `until`, `revision`, `pages`, `generation`, `last_error_code`. Partial unique index `p2_one_job(connection) WHERE status='OPEN'`.
14. `p2_stage` (`phase2a_local.py`) — `job` FK -> `p2_jobs(id)`, `external`, `payload`. PK `(job, external)`.
15. `p2_catalogue` (`phase2a_local.py`) — `connection` FK -> `p2_connections(id)`, `external`, `payload`, `active`. PK `(connection, external)`.
16. `p2_mappings` (`phase2a_local.py`) — `id` PK, `connection` FK -> `p2_connections(id)`, `kind` (`SKU`|`WAREHOUSE`), `local`, `external`, `active`, `priority`, `version`. Partial unique indexes `p2_mapping_local(connection, kind, local) WHERE active=1` and `p2_mapping_external(connection, kind, external) WHERE active=1`.
17. `p2_inventory_policy` (`phase2b_local.py`) — `connection` PK FK -> `p2_connections(id)`, `payload`, `version`.
18. `p2_inventory_observation` (`phase2b_local.py`) — `connection` FK -> `p2_connections(id)`, `sku`, `context`, `payload`. PK `(connection, sku)`.
19. `p2_order_route` (`phase2b_local.py`) — `partner`, `order_id`, `connection` FK -> `p2_connections(id)`, `provider`, `store`, `operation_id` UNIQUE, `fingerprint`, `status`, `external_id`, `claim`, `lines`, `generation`. PK `(partner, order_id)`; UNIQUE `(connection, external_id)`.
20. `p2_order_action` (`phase2b_local.py`) — `partner`, `order_id`, `action_id`, `kind`, `fingerprint`, `status`, `external_id`. PK `(partner, order_id, action_id)`; FK `(partner, order_id)` -> `p2_order_route(partner, order_id)`.

#### D. Merchant OAuth & Credential Store (`merchant_auth.py`)
21. `oauth_sessions` — `nonce_hash` PK, `connection_id`, `partner_id`, `shop`, `phase` (`INVITE`|`CALLBACK`), `expires_at`.
22. `merchant_credentials` — `connection_id` PK, `partner_id`, `shop` UNIQUE, `encrypted_payload` BLOB (Fernet), `updated_at`.

#### E. API Transaction Trail Store (`api_trail.py`)
23. `api_transaction_trail` — `id` PK, `created_at`, `direction` (`INBOUND`|`OUTBOUND`|`AUDIT`), `provider` (`SHOPIFY`|`UNIWARE`|`INTERNAL`), `correlation_id`, `operation_id`, `partner_id`, `endpoint`, `http_status`, `duration_ms`, `outcome` (`SUCCESS`|`HTTP_ERROR`|`TRANSPORT_ERROR`|`BUSINESS_ERROR`|`REDIRECT`|`ACCESS_ATTEMPT`), `expires_at`, `payload` BLOB (GZIP). Indexes: `trail_expiry(expires_at)`, `trail_correlation(correlation_id, created_at)`, `trail_partner(partner_id, created_at)`.

### 3.2 Transaction Boundaries & Cross-Store Atomicity
- Each SQLite store uses local `BEGIN IMMEDIATE` single-DB transactions.
- **No distributed or cross-store transactions exist** between `p2_*` (commerce), `operations`/`operation_recovery`, `integration_incidents`, `webhook_events`/`lifecycle_projection`, `merchant_credentials`, and `api_transaction_trail`.

---

## 4. Actual Normalized Event Inventory & Payload Schemas

### 4.1 Lifecycle Normalized Events (`ShopifyEventNormalizer`, `connector/event_normalizer.py`)
All lifecycle events share a `schema_version: 1` outer envelope:
```json
{
  "schema_version": 1,
  "provider": "SHOPIFY",
  "partner_id": "<partner_id>",
  "external_store_id": "<shop_domain>",
  "source_event_id": "<X-Shopify-Event-Id || X-Shopify-Webhook-Id>",
  "source_topic": "<topic>",
  "received_at": "<ISO-8601 UTC>",
  "external_resource_id": "<gid://shopify/...>",
  "external_order_id": "gid://shopify/Order/<id>",
  "external_shipment_id": "gid://shopify/Fulfillment/<id> | null",
  "order_reference": "HT-TEST-...",
  "source_updated_at": "<ISO-8601 timestamp | null>",
  "event_type": "<EVENT_TYPE>",
  "data": {}
}
```

| `event_type` | Source Shopify Topics | `external_resource_id` | `source_updated_at` | `data` Payload Schema |
|---|---|---|---|---|
| `ORDER_SNAPSHOT` | `orders/updated`, `orders/cancelled` | `Order` GID | `order.updatedAt` | `{"financial_status": str, "raw_financial_status": str, "fulfillment_status": str, "cancelled_at": str\|null, "total_refunded": {"amount": str, "currency": str}}` |
| `SHIPMENT_SNAPSHOT` | `fulfillments/create`, `fulfillments/update` | `Fulfillment` GID | `fulfillment.updatedAt` | `{"shipment_status": str, "raw_shipment_status": str, "provider_status": str, "quantity": int, "tracking": [{"courier": str\|null, "awb": str\|null}]}` |
| `DELIVERY_MILESTONE` | `fulfillment_events/create` | `FulfillmentEvent` GID | `event.happenedAt` | `{"delivery_status": str, "raw_delivery_status": str, "happened_at": str}` |
| `REFUND_SNAPSHOT` | `refunds/create` | `Refund` GID | `null` *(omitted!)* | `{"refund_amount": {"amount": str, "currency": str}, "created_at": str, "transactions": [{"external_transaction_id": str, "kind": str, "status": str, "test": bool, "amount": {"amount": str, "currency": str}}]}` |
| `RETURN_SNAPSHOT` | `returns/close` | `Return` GID | `null` *(omitted!)* | `{"return_status": str, "quantity": int}` |

**Status Enumerations in `event_normalizer.py`:**
- `ORDER_FINANCIAL_STATUS`: `PENDING->PAYMENT_PENDING`, `AUTHORIZED->AUTHORIZED`, `PAID->PAID`, `PARTIALLY_PAID->PARTIALLY_PAID`, `PARTIALLY_REFUNDED->PARTIALLY_REFUNDED`, `REFUNDED->REFUNDED`, `VOIDED->VOIDED`, `EXPIRED->EXPIRED` (else `UNKNOWN`).
- `SHIPMENT_STATUS`: `CONFIRMED`, `LABEL_PRINTED`, `LABEL_PURCHASED`, `READY_FOR_PICKUP`, `PICKED_UP`, `IN_TRANSIT`, `OUT_FOR_DELIVERY`, `DELIVERED`, `ATTEMPTED_DELIVERY->DELIVERY_ATTEMPTED`, `FAILURE->DELIVERY_FAILED`, `CANCELED->CANCELLED`, `FULFILLED` (else `UNKNOWN`).

### 4.2 Inventory Normalized Event (`inventory_event_processor.py`)
Processed separately from `LifecycleProjection` for topic `inventory_levels/update`:
```json
{
  "provider": "SHOPIFY",
  "external_store_id": "<shop_domain>",
  "external_inventory_item_id": "<digits>",
  "external_location_id": "<digits>",
  "available_quantity": 0,
  "source_updated_at": "<UTC microseconds ISO-8601>",
  "source_event_id": "<event_id || webhook_id>"
}
```

### 4.3 Event Ingestion & Projection Gaps Affecting Support
- `REFUND_SNAPSHOT` and `RETURN_SNAPSHOT` leave `source_updated_at = None`, causing `LifecycleProjection.apply()` to hit the `else` branch and compare `existing["data"] == encoded` (raising `RECONCILE` if data differs).
- `LifecycleProjection` does not publish an internal domain event bus / outbox when state changes (e.g., `DELIVERY_FAILED`, `CANCELLED`, `REFUND_SNAPSHOT`, `RETURN_SNAPSHOT`)—support cannot currently subscribe to proactive triggers without adding an event emission/outbox hook or polling projection changes.
- `ShopifyEventNormalizer` rejects all non-test orders (`test is not True`) and all references not starting with `HT-TEST-`.

---

## 5. Existing Services Reusable by Customer Support

1. **`OrderService` (`connector/phase2b_orders.py`)** — Authoritative connector-layer service for:
   - `route(partner_id, order_id)` — Resolving historical `connection_id`, `provider`, `store_id`, `external_id`, and execution status for an order (even when the partner switched providers and the original connection is `DRAINING`).
   - `read(partner_id, order_id, kind)` — Live read-only `status`, `shipments` (with `trackingInfo`), `returns` via original pinned connection.
   - `action(partner_id, order_id, action_id, kind, actor)` — Idempotent, backend-approval-gated (`OrderSource.approved_action`) execution of `CANCEL`, `REFUND`, and `RETURN`, with one-active-action concurrency guard (`IN_PROGRESS`/`UNCERTAIN`/`CANCELLATION_SUBMITTED` blocks overlapping actions).
   - `actions(partner_id, order_id)` — Historical after-sales action status list.
2. **`Phase2AService` & `LifecycleRepository` (`connector/phase2a.py`)** — Partner eligibility (`partner`), connection lookup/snapshots (`list_connections`, `snapshot`), SKU/warehouse mapping visibility (`mappings`, `catalogue`).
3. **`IntegrationRouter` / `GuardedProvider` (`connector/integration_contracts.py`)** & **`ShopifyAdapter` (`connector/shopify_adapter.py`)** — Provider-agnostic interface (`CommerceProvider`) and low-level `ShopifyAfterSales`/`ShopifyCancellation`/`ShopifyCommerce` adapters.
4. **`LifecycleProjection` (`connector/lifecycle_projection.py`)** — Partner- and store-scoped read model (`get(...)`) for `ORDER_SNAPSHOT`, `SHIPMENT_SNAPSHOT`, `DELIVERY_MILESTONE`, `REFUND_SNAPSHOT`, `RETURN_SNAPSHOT`.
5. **`IncidentManager` & `IncidentRecovery` (`connector/incidents.py`, `connector/incident_recovery.py`)** — Existing technical/ops/finance incident ledger (`integration_incidents`) with immutable audit trail (`integration_incident_actions`) and dead-letter webhook retry; reusable for **linking** a support ticket/subcase to an upstream integration incident rather than replacing incident management.
6. **`FinancialRecovery` & `ShopifyReconciliation` (`connector/financial_recovery.py`, `connector/reconciliation.py`)** — Read-only reconciliation & cancellation verification (`inspect_order_creation`, `verify_cancellation`) when a support-triggered action hits `UNCERTAIN` or `CANCELLATION_SUBMITTED`.
7. **`MonitoringService` & `LocalTrail` (`connector/phase2c.py`, `connector/api_trail.py`)** — Correlation (`trace_context`, `correlation_id`), fail-closed `AUDIT`/`ACCESS_ATTEMPT` logging pattern, and sanitized diagnostics lookup (for technical escalations).
8. **`AdminPrincipal` & `authorize` (`connector/admin_api.py`)** — Existing partner-scoped admin RBAC pattern (`CUSTOMER_CARE`, `OPERATIONS_ADMIN`, `FINANCE_ADMIN`, `TECHNICAL_ADMIN`, `SUPER_ADMIN`).

---

## 6. Missing Integration Contracts & Capabilities

### 6.1 Missing Canonical Backend Contracts (Required External Interfaces)
1. **Customer Identity & Order Ownership Contract** — No `CustomerPrincipal` or `CustomerOrderRepository` exists in this repo to verify that an end-customer owns `order_id`, retrieve customer contact channels, or isolate customer PII.
2. **Authoritative Order, Payment, Wallet & Settlement Contracts** — `OrderSource` (`phase2b_orders.py`) only defines `approved_order` and `approved_action` for test writes. Missing:
   - Canonical customer-facing order summary (items, SKU, partner attribution per line item/shipment, paid amount, payment method, rewards/wallet used, refund eligibility, return window).
   - Health Tribe real payment/wallet/settlement refund executor (remember `BACKEND_HANDOVER.md`: real refunds happen in Health Tribe payment system; Shopify mirror must not double-refund).
   - Approval creation / workflow bridge (`create_approved_action` or policy-evaluated approval token) so support resolution actions can obtain a canonical `ApprovedAction` after policy/manager approval.
3. **Production Partner, Master & Connection Repositories** — `PartnerRepository`, `MasterData`, `LifecycleRepository`, `OrderRepository`, `MonitoringRepository` only have SQLite reference/test implementations or unimplemented Protocols here; PostgreSQL implementations live in the external Health Tribe backend.
4. **Partner Subcase / Multi-Partner Order Attribution** — `p2_order_route` keys by `(partner_id, order_id)` assuming a single partner per `order_id` (or separate `order_id` per partner sub-order). If a customer checkout spans multiple partners, a parent customer order -> partner sub-order mapping contract is absent in this repo.

### 6.2 Missing Support Domain & Platform Capabilities
1. **Ticket & Subcase Domain** — No ticket entities, hierarchical categories, dynamic routing rules, partner subcases, agent queues, assignment/reassignment, internal notes vs customer replies, or status state machine.
2. **SLA & Escalation Engine** — No SLA calendars, response/resolution timers, breach detection, or automated escalation rules.
3. **Policy Versioning & Resolution Engine** — No versioned support/return/refund/SLA policies, automated eligibility checks, or dual-approval workflows for monetary/goodwill resolutions.
4. **Event-Driven Proactive Triggers & Outbox** — `LifecycleProjection` and `IncidentManager` do not emit internal domain events (e.g., `DELIVERY_FAILED`, `CANCELLATION_FAILED`, `REFUND_MISMATCH`, `RETURN_CLOSED`, `SLA_BREACH`) to auto-create/update tickets.
5. **Customer & Partner Notification Service** — Zero outbound notification channels (email, SMS, WhatsApp, in-app push, partner portal alerts). Existing Shopify calls explicitly disable customer notifications (`notifyCustomer=false`, `sendReceipt=false`).
6. **Evidence & Attachment Management** — No pre-signed object storage (e.g., S3) upload/download, virus/MIME/size validation, or evidence linkage (photos, unboxing videos, courier PODs).
7. **Scheduling / Distributed Job Supervision** — `AutomaticLifecycleWorker` is a single-host `fcntl.flock` polling loop; no distributed cron/scheduler/lease mechanism for SLA checks, stale-ticket reminders, proactive delay detection, or cancellation verification polling.
8. **Optional AI Assistance Boundary** — No AI triage, summary, or draft-reply abstraction, and no PII-redaction/prompt-injection/human-in-the-loop guardrails for AI tools.

---

## 7. Customer Support vs Commerce Ownership Boundaries

| Domain Concern | Authoritative Owner | Support Module Role |
|---|---|---|
| Orders, line items, pricing, taxes, discounts, shipping address | **Health Tribe Backend (Commerce Core)** | Read-only reference via canonical backend contract (`OrderId`, `OrderReference`); never duplicates order master state. |
| Payments, customer refunds, rewards/wallet, settlements | **Health Tribe Backend (Payments/Finance)** | Triggers/requests approved financial actions via canonical finance/approval contracts; records support resolution intent & links `action_id`/`operation_id`. |
| Inventory & warehouse allocation | **Health Tribe Commerce + Provider Inventory** | Read-only context (e.g., out-of-stock incident check); never mutates stock directly. |
| Provider order handoff, pinned route, provider cancel/refund/return mirror | **Integration Connector (`OrderService`, `ShopifyAdapter`)** | Invokes `OrderService.read` (status/shipments/returns) and `OrderService.action` (only with canonical `ApprovedAction` + idempotency key). |
| Integration technical/webhook/sync failures | **Integration Incidents (`IncidentManager`, `FinancialRecovery`)** | Links support tickets/subcases to `incident_id` (`integration_incidents`) for visibility & escalation; does not mutate `webhook_events` directly. |
| Tickets, categories, routing, subcases, queues, SLAs, escalations, policy snapshots, customer comms, evidence metadata, support audit, AI drafts | **Customer Support Module** | **Sole authoritative owner.** Stores immutable policy version snapshot at ticket/resolution time and correlates via `partner_id`, `order_id`, `action_id`, `incident_id`, `correlation_id`. |

---

## 8. Proposed Support Schema & Table Reuse Matrix

### 8.1 Existing Tables Reused (Read-Only or Via Existing Services)

| Existing Table | Reuse Mode by Support | Purpose |
|---|---|---|
| `p2_order_route` (or prod equivalent) | Read via `OrderService.route` / `actions` | Determine pinned `(partner_id, connection_id, provider, store_id, external_id)` and dispatch status (`SUCCEEDED`/`UNCERTAIN`). |
| `p2_order_action` | Read/Write via `OrderService.action` / `actions` | Track and guard provider-level `CANCEL`/`REFUND`/`RETURN` execution (`action_id` linked from support resolution). |
| `p2_connections` | Read via `Phase2AService.snapshot` | Verify active/draining historical connection & partner ownership. |
| `lifecycle_projection` | Read via `LifecycleProjection.get` (or new partner-order query) | Show normalized `ORDER_SNAPSHOT`, `SHIPMENT_SNAPSHOT`, `DELIVERY_MILESTONE`, `REFUND_SNAPSHOT`, `RETURN_SNAPSHOT` on ticket timeline. |
| `integration_incidents` & `integration_incident_actions` | Read / Link via `IncidentManager` | Surface linked `OPERATION`/`WEBHOOK` incidents inside support/partner subcases; keep technical retry in `IncidentRecovery`. |
| `operations` & `operation_recovery` | Read via `FinancialRecovery` | Surface `UNCERTAIN` mutation evidence and `CANCELLATION_VERIFIED` state on ticket resolution panel. |
| `api_transaction_trail` | Read/Write via `MonitoringService` / `TrailMiddleware` | Correlate support-initiated API calls via `correlation_id` and audit sensitive support/diagnostic reads (separate support audit table recommended for business audit!). |

### 8.2 Proposed New Support Tables (PostgreSQL Target — Not Created in Phase 0)

| Proposed Table | Core Columns & Keys | Purpose |
|---|---|---|
| `support_categories` | `category_id` PK, `parent_id` FK self, `code` UNIQUE, `name`, `active`, `default_priority`, `default_queue_id`, `policy_key` | Hierarchical taxonomy (e.g., Delivery > Delayed / Damaged / Missing Item). |
| `support_policies` | `(policy_key, version)` PK, `rules_json` JSONB, `effective_from`, `effective_to`, `created_by`, `checksum` | Versioned SLA targets, auto-refund/return thresholds, approval matrices, evidence rules. |
| `support_queues` | `queue_id` PK, `code` UNIQUE, `scope` (`PLATFORM`\|`PARTNER`\|`FINANCE`\|`OPS`), `routing_rules_json`, `active` | Dynamic agent/team queues. |
| `support_tickets` | `ticket_id` PK, `ticket_number` UNIQUE, `customer_id` (canonical), `order_id`, `partner_id` nullable (for multi-partner parent), `category_id` FK, `policy_key`, `policy_version`, `priority`, `severity`, `status`, `source` (`CUSTOMER`\|`PROACTIVE_EVENT`\|`ADMIN`), `source_event_key` UNIQUE nullable, `assigned_queue_id`, `assigned_actor_id`, `sla_first_response_due_at`, `sla_resolution_due_at`, `breached_at`, `version`, `created_at`, `updated_at`, `closed_at` | Customer-facing ticket anchor; snapshots `policy_version` and deduplicates proactive creation via `source_event_key`. |
| `support_subcases` | `subcase_id` PK, `ticket_id` FK, `partner_id`, `connection_id` nullable, `order_id`, `provider` nullable, `external_order_id` nullable, `linked_incident_id` nullable, `status`, `assigned_actor_id`, `sla_due_at`, `version`, `created_at`, `updated_at`, UNIQUE `(ticket_id, partner_id, order_id)` | Partner-isolated execution & escalation unit (allows platform CS to coordinate partner fulfilment/ops without leaking cross-partner data). |
| `support_messages` | `message_id` PK, `ticket_id` FK, `subcase_id` FK nullable, `visibility` (`CUSTOMER_PUBLIC`\|`PARTNER_SHARED`\|`INTERNAL_ONLY`), `author_type` (`CUSTOMER`\|`AGENT`\|`PARTNER`\|`SYSTEM`\|`AI_DRAFT`), `author_id`, `body_sanitized`, `channel`, `external_message_id`, `created_at` | Strict audience-scoped conversation thread (prevents internal/partner notes leaking to customers). |
| `support_evidence` | `evidence_id` PK, `ticket_id` FK, `subcase_id` FK nullable, `uploaded_by_type`, `uploaded_by_id`, `kind` (`PHOTO`\|`VIDEO`\|`POD`\|`INVOICE`\|`LOG_REF`), `storage_key`, `sha256`, `mime_type`, `size_bytes`, `scan_status`, `created_at` | S3/object-store evidence references (binary blobs never stored in DB or `api_transaction_trail`). |
| `support_resolution_actions` | `resolution_id` PK, `ticket_id` FK, `subcase_id` FK nullable, `idempotency_key` UNIQUE, `action_kind` (`CANCEL`\|`REFUND`\|`RETURN`\|`WALLET_CREDIT`\|`REPLACEMENT`\|`NO_ACTION`), `requested_amount`, `currency`, `requested_by`, `approval_status` (`NOT_REQUIRED`\|`PENDING`\|`APPROVED`\|`REJECTED`), `approved_by`, `approved_at`, `canonical_action_id` nullable, `operation_id` nullable, `execution_status`, `external_id`, `failure_reason`, `created_at`, `updated_at` | Bridges support resolution decisions -> approval gate -> `OrderService.action` / Health Tribe Finance without duplicating commerce state. |
| `support_sla_events` | `id` PK, `ticket_id` FK, `subcase_id` FK nullable, `event_kind` (`STARTED`\|`PAUSED`\|`RESUMED`\|`WARNING`\|`BREACHED`\|`ESCALATED`), `due_at`, `triggered_at`, `escalation_level`, `target_queue_id` | Auditable SLA timeline & scheduled job state. |
| `support_audit_log` | `id` BIGSERIAL PK, `ticket_id`, `subcase_id`, `partner_id`, `actor_id`, `actor_role`, `action`, `before_json`, `after_json`, `correlation_id`, `created_at` | Append-only DB-trigger-protected business audit trail (distinct from `api_transaction_trail` 30d/90d quota-limited operational log). |
| `support_outbox` | `outbox_id` PK, `aggregate_type`, `aggregate_id`, `event_type`, `dedupe_key` UNIQUE, `payload_json`, `status`, `attempts`, `next_attempt_at`, `created_at` | Transactional outbox for notifications, commerce sync, and AI async jobs. |

---

## 9. Security & Data Isolation Risks

1. **Partner-Level Data Isolation (`partner_id` Scoping):**
   - `AdminPrincipal.partner_ids` enforces partner membership in `admin_api.py`, but `CUSTOMER_CARE` agents in platform support may need cross-partner ticket views for a single customer order while **partner portal users** (`PARTNER_ADMIN` / `PARTNER_OPS`) must be strictly restricted to `support_subcases` matching their `partner_id` and `visibility = 'PARTNER_SHARED'`.
   - Never expose `INTERNAL_ONLY` agent notes, other partners' subcases, or `api_transaction_trail` raw/sanitized bodies to customers or partner users.
2. **Customer Ownership & IDOR Prevention:**
   - Currently no customer auth exists in this codebase. Customer support endpoints must enforce canonical `customer_id == ticket.customer_id` and `customer_id == order.customer_id` server-side—never trust `order_id`, `partner_id`, or `ticket_id` from URL/query alone.
3. **RBAC Gaps Observed in Existing Code:**
   - `admin_api.py:584` excludes `CUSTOMER_CARE` from `POST /incidents/{incident_id}/actions` even though `incidents.py:20` routes `TRACKING_UPDATE_FAILED` to `responsible_team = "CUSTOMER_CARE"`. Support RBAC must define clear permissions for `CUSTOMER_CARE` vs `SUPPORT_LEAD` vs `OPERATIONS_ADMIN` vs `FINANCE_ADMIN` vs `TECHNICAL_ADMIN` vs `SUPER_ADMIN`.
   - `assignee_validator` in `admin_api.py` is optional (`None` by default, which causes `ASSIGN` to return `403`). Must be wired in production.
4. **PII & Secrets in `api_transaction_trail`:**
   - `TrailMiddleware` currently only intercepts `/webhooks/shopify`, `/api/v1/integration/partners/`, and `/api/v1/integration/oauth/`. If `/api/v1/support/` routes are mounted on the same app and `TrailMiddleware` is extended, note that `api_trail.py` `SENSITIVE` redacts `message`, `note`, `email`, `phone`, `address`, `customer`, `remarks`, `returnReasonNote`, `trackingInfo`, etc. Customer support messages and evidence must live in dedicated access-controlled support tables—not in `api_transaction_trail`—and any `trace_context` propagation must never inject PII into structured trail fields.
   - Because `MonitoringService.audit()` shares `LocalTrail` quota (`100 MiB`), trail quota exhaustion would block monitoring reads (`503`). Support audit logs (`support_audit_log`) must be decoupled from `api_transaction_trail` quota.
5. **Webhook & Worker Trust Boundary:**
   - `webhook_receiver.py` uses a static `allowed_shops` set; production must authenticate shops against active/draining `ConnectionRepository` records before associating events with a `partner_id` or triggering proactive support tickets.
   - `LifecycleProcessor` uses `allowed_orders` test allowlist and rejects non-test orders. Production rollout must replace this with canonical order lookup and store->partner resolution.
6. **AI Assistance Risks:**
   - Prompt injection via customer messages/merchant product titles, PII leakage to external LLM providers, and unauthorized autonomous financial actions. AI must be strictly read/draft-only (`AI_DRAFT`), never directly calling `OrderService.action` or `FinancialRecovery`.

---

## 10. Idempotency, Concurrency & Financial Consistency Requirements

1. **Idempotent Resolution Actions:**
   - Every support-initiated cancellation, refund, return, or wallet credit must carry a deterministic `idempotency_key` (persisted in `support_resolution_actions` before external dispatch) mapped to a single canonical `action_id` (`OrderService.action`) and `operation_id` (`OperationLedger`).
2. **Optimistic Concurrency & Locking:**
   - `support_tickets` and `support_subcases` must carry integer `version` columns for optimistic locking on agent assignment, status transitions, and SLA updates (matching `p2_mappings`/`p2_inventory_policy` `expected_version` pattern).
   - Follow `LocalPhase2BRepository.begin_action` pattern: forbid concurrent overlapping financial/after-sales resolution actions on the same `(partner_id, order_id)` while any action is `IN_PROGRESS`, `UNCERTAIN`, or `CANCELLATION_SUBMITTED`.
3. **Policy Snapshotting:**
   - Bind `(policy_key, policy_version)` to `support_tickets` at creation (and re-record at approval/resolution) so mid-flight policy edits do not retroactively alter open ticket SLA targets or refund eligibility.
4. **No Double-Refund / Financial Authority Separation:**
   - `BACKEND_HANDOVER.md` mandates real customer refunds remain in Health Tribe's payment system, and `ShopifyCancellation` passes `refund=False`. Support must never execute both a Health Tribe payment refund and a Shopify live gateway refund for the same settlement liability.
   - `ShopifyClient` never retries mutations and raises `UncertainWriteError`; `ProtectedWriteExecutor` marks `UNCERTAIN`; `FinancialRecovery` records evidence with `retry_allowed=False`. Support resolution UI/workflows must treat `UNCERTAIN` and `CANCELLATION_SUBMITTED` as pending reconciliation—never auto-retrying mutations.
5. **Proactive Ticket Deduplication:**
   - Proactive ticket creation from normalized lifecycle events (`DELIVERY_FAILED`, `REFUND_MISMATCH`, `CANCELLATION_FAILED`, etc.) must enforce a unique `source_event_key` (e.g., `(provider, partner_id, store_id, event_type, resource_id)` or `(source_topic, event_id)`) so webhook redeliveries or worker restarts never spawn duplicate tickets.
6. **Outbox & Transactional Consistency:**
   - Ticket state changes, `support_audit_log` inserts, and `support_outbox` rows (notifications, commerce calls) must commit in the same PostgreSQL transaction (`BEGIN ... COMMIT`), avoiding the SQLite multi-DB non-atomicity present in the local prototype.

---

## 11. Proposed Implementation Phases & Test Strategy

> **Phase 0B Reconciliation Note:** The 5-phase outline and `shopify/run_regression.py` note below capture the initial Phase 0 discovery proposal (at which time `shopify/run_regression.py` ran `24` modules / `326` tests). In Phase 0B, this outline was reconciled with the V4.0 specification into a single authoritative roadmap in [SUPPORT_IMPLEMENTATION_PLAN.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_IMPLEMENTATION_PLAN.md) (`Phase 1A`..`Phase 5B`), with support tests isolated under `customer_support/tests/` ([SUPPORT_TEST_MATRIX.md](file:///Users/nirmalapanchole/health-tribe-integrations/customer_support/docs/SUPPORT_TEST_MATRIX.md)) and `shopify/run_regression.py` left untouched (latest verified baseline: `355 / 355` across `26` modules).

### Proposed Phases (Gated — Do Not Start Without Approval)
- **Phase 1: Core Support Domain Contracts, Policy & Ticket Lifecycle (Provider-Agnostic)**
  - Define Python `Protocol` repositories (`TicketRepository`, `SubcaseRepository`, `PolicyRepository`, `CategoryRepository`, `SupportAuditSink`, `CommerceBridge`, `ApprovalBridge`), state machines, optimistic concurrency, policy snapshotting, SQLite reference repository for local tests, and FastAPI admin/agent routers.
- **Phase 2: Commerce & Integration Bridge (Read Views, Proactive Events & Gated Resolutions)**
  - Wire read-only order/shipment/return/incident views (`OrderService.route`/`read`/`actions`, `LifecycleProjection`, `IncidentManager`), deterministic idempotency bridge to `OrderService.action` via canonical `ApprovedAction`, and idempotent proactive ticket trigger consumer from normalized lifecycle events & `integration_incidents`.
- **Phase 3: SLA Engine, Dynamic Routing, Partner Subcases & Notifications/Outbox**
  - Implement hierarchical category routing, queue assignment, SLA calculation & breach/escalation worker (distributed-lease-ready contract), partner portal subcase endpoints with strict `PARTNER_SHARED` visibility isolation, and transactional `support_outbox` + `NotificationProvider` protocol.
- **Phase 4: Customer Endpoints, Evidence Storage & Optional AI Assist**
  - Implement customer-scoped endpoints (gated by canonical `CustomerPrincipal`), `EvidenceStorageProvider` (signed upload URLs, MIME/size/scan state machine), and `AIAssistantProvider` (`AI_DRAFT` / summarization only with PII redaction and zero write authority).
- **Phase 5: Production PostgreSQL Handover & E2E Verification**
  - Reconcile PostgreSQL migrations with Health Tribe backend team, replace SQLite reference stores, wire distributed locks/workers, and execute full E2E staging suite.

### Test Strategy
- Maintain **Python 3.9 compatibility** (`from typing import Optional, List, Dict, FrozenSet, Literal`; no PEP 604 `X | Y` type annotations at runtime) and **Shopify API `2026-10`**.
- Extend `shopify/run_regression.py` (`SAFE_TESTS`) with dedicated provider-neutral support test modules (mocked repositories/providers, temp SQLite DBs, no live Shopify/AWS calls), preserving all 326 existing passing tests.
- Mandatory test categories per phase:
  1. Cross-partner & cross-customer isolation (`403`/`404` on mismatched `partner_id`/`customer_id`, `INTERNAL_ONLY` message leak prevention).
  2. Role matrix & assignee validation (`CUSTOMER_CARE`, `OPERATIONS_ADMIN`, `FINANCE_ADMIN`, `TECHNICAL_ADMIN`, `SUPER_ADMIN`, `PARTNER_*`, `CUSTOMER`).
  3. Idempotency & concurrency (duplicate proactive events, concurrent resolution action claims, stale `expected_version` -> `409`, `UNCERTAIN` blocking follow-up actions).
  4. Policy versioning & SLA state transitions (snapshot immutability, pause/resume/breach/escalation).
  5. Python 3.9 AST/runtime compatibility check across all new files.

---

## 12. Explicit Blockers & Unresolved Decisions

### 12.1 Blockers / Unavailable Dependencies in Current Workspace
1. **Health Tribe Main Backend Repository Absent:** Canonical PostgreSQL schema, existing `users`/`customers`/`partners`/`orders`/`payments`/`wallets`/`skus`/`warehouses` tables, auth middleware (`AdminPrincipal` & customer JWT/session), and `PartnerRepository`/`MasterData`/`OrderSource` implementations are **unavailable** in this workspace.
2. **Production Infrastructure Absent:** No Alembic/SQL migration runner, no PostgreSQL connection pool, no distributed scheduler/queue (Celery/RQ/SQS/PG advisory locks), no S3 bucket/evidence scanner, and no Email/SMS/WhatsApp notification provider exist here.
3. **Production Writes Intentionally Disabled:** `OrderService(allow_test_writes=False)`, `ShopifyOrderWriter(test_mode=True)`, `ShopifyEventNormalizer` (`HT-TEST-` + `test=True` guards), and `LifecycleProcessor` (`allowed_orders` allowlist) block non-test orders; live production flows cannot execute until backend handover replaces test guards.
4. **Live Shopify `2026-10` & Independent Merchant OAuth Unverified in Phase 2B/2C:** `test_phase2a.py`, `test_phase2b_*.py`, and `test_phase2c.py` ran against mocked HTTP transports/fixtures; live `2026-10` dummy-store E2E and public app OAuth install remain pending.
5. **`Uniware` Provider Unimplemented:** `SUPPORTED_PROVIDERS` includes `"UNIWARE"`, but zero Uniware adapter/client code exists.

### 12.2 Unresolved Architecture & Product Decisions Requiring Stakeholder Sign-Off
1. **Multi-Partner Order Model:** When one customer checkout contains items from multiple partners, does Health Tribe create one `order_id` per partner or one parent `customer_order_id` with multiple partner sub-orders? (Determines `support_tickets` vs `support_subcases` cardinality.)
2. **Approval Authority for Financial Resolutions:** Can support agents trigger `OrderService.action` (`CANCEL`, `REFUND`, `RETURN`) via a backend `ApprovalBridge` within policy thresholds, or must `FINANCE_ADMIN` / backend checkout service pre-issue `ApprovedAction` asynchronously?
3. **Refund Accounting Boundary:** Confirm when a support-approved refund executes solely in Health Tribe Payments vs also invoking `ShopifyAfterSales.create_refund` (mirroring vs double-refund risk).
4. **Return Restock & Reason Taxonomy:** `ShopifyAfterSales.create_return` currently hardcodes `returnReason="DEFECTIVE"` and `ShopifyAfterSales.create_refund` hardcodes `restockType="NO_RESTOCK"`. Must these be parameterized by support category/policy for production?
5. **`CUSTOMER_CARE` Incident Action Permission:** Resolve whether `CUSTOMER_CARE` should gain `POST /incidents/{incident_id}/actions` access for `responsible_team == "CUSTOMER_CARE"` (e.g., `TRACKING_UPDATE_FAILED`), or interact strictly via linked `support_tickets`.
6. **SLA Calendar & Timezone Policy:** Business hours/holidays (IST) vs 24x7 clock, and SLA pause rules while awaiting customer reply or partner subcase response.
7. **Evidence Storage & Retention Policy:** S3 bucket ownership, max file size/types, malware scanning requirement, and PII retention/deletion rules (India DPDP compliance).
8. **AI Assistance Scope:** Whether AI assistance is enabled in Phase 4, approved LLM provider/data residency, and strict confirmation that AI is draft/classification-only.
