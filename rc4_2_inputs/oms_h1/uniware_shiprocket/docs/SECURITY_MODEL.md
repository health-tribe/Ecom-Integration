# Security & Reliability Model

## 1. Mandatory Security Controls Implemented
1. **Tenant & Partner Isolation**:
   - Uniware routes resolve `Seller(partner_id, connection_id, third_party_shipping, generation)` from hashed token digest and re-verify active status + generation on backend operations (returning HTTP 401 on `PermissionError` if revoked mid-flight).
   - Shiprocket `ShiprocketClient._check` verifies `scope.account_id == self.account_id` and `authorize(scope, action, params) is True` before every read and write.
   - `admin_contracts._authorize` enforces `AdminPrincipal.role` AND `partner_id in principal.partner_ids` for `SELLER`-scoped grants.
2. **Credential & Token Security**:
   - Uniware uses `POST /authToken` (never passwords in query strings), PBKDF2-HMAC-SHA256 (`600,000` iterations) in fixture store, SHA-256 token digests, generation-based revocation, and `Cache-Control: no-store`.
   - Shiprocket credentials are injected via callable from a secret manager (Fernet/MultiFernet in canonical PG `commerce_integration_credentials`); Bearer token cached conservatively (`3600s`), cleared under `asyncio.Lock` on read-only 401, never logged.
   - Webhook auth (`shipping_webhook.py`) binds opaque `endpoint_id` (no provider name in URL) to `x-api-key` checked with `hmac.compare_digest`.
3. **Input Validation & Data Minimization**:
   - Bounded 1 MiB streaming JSON reader (`bounded_json` & `shipping_webhook.py`) rejecting `NaN`/`Infinity` (`parse_constant`), non-JSON `415`, and oversized payloads `413`.
   - `uniware.py` validation errors omit raw request bodies/PII.
   - `project_rows` strictly allowlists `ProductProjection` and `OrderProjection`; health records, assessments, recommendation context, and internal secrets are stripped.
   - `SelfShipping.trackingURL` restricts scheme to `http(s)://` and validates ISO dates.
   - `ShiprocketClient` sets `follow_redirects=False`, `trust_env=False`, `timeout=15.0`, rejects 3xx redirects, and enforces strict email/pincode/phone formats.
4. **Mutation Safety & Idempotency**:
   - `allow_mutations=False` and `allow_cod=False` by default on `ShiprocketClient` and `create_commerce_admin_router`.
   - Deterministic `Scope.key(action)` + `Scope.source_id` (excluding `account_id` and `generation` so provider/account switching never duplicates a package order).
   - Backed by Shopify's `OperationLedger` (`BEGIN IMMEDIATE`, payload fingerprint conflict check -> `OperationConflict`).
   - Any timeout, cancellation (`BaseException`), 401/429, or missing evidence marks operation `UNCERTAIN` (`asyncio.shield` prevents cancellation from losing the transition); no blind retries.
5. **Private Shipping Label Handling (`document_loader.py` — Phase 6B Hardened)**:
   - Labels fetched privately via `PrivateDocumentLoader` (`_PinnedPoolTransport` + `_PinnedResponseStream(httpx.AsyncByteStream)`), enforcing approved HTTPS port-443 origins, non-blocking DNS resolution inside end-to-end `total_timeout_seconds`, connection-layer IP pinning + TLS SNI verification, fail-closed blocking of ALL `::ffff:0:0/96` IPv4-mapped IPv6, CGNAT (`100.64.0.0/10`), non-global, and zone-scoped IPs, no redirects, `application/pdf` MIME, `%PDF-` magic header, `<= 5 MiB`, and SHA-256 verification. Raw provider URLs, query tokens, and document contents are never exposed to customer UI, error messages, or logs.
6. **Metadata-Only Logging**:
   - `ShiprocketClient` writes `METADATA_ONLY` records to `LocalTrail.record` using sanitized path templates (`/orders/show/{id}`, `/shipments/{id}`, `/courier/track/awb/{id}`, `/courier/track/shipment/{id}`, `/ndr/{id}`), never storing tokens, customer addresses, tracking numbers, or raw bodies.
7. **Financial Event Isolation**:
   - Neither Uniware `/orders/cancel` nor Shiprocket tracking webhooks can directly trigger customer refunds, wallet credits, or partner settlements.

## 2. Production Host Security Requirements (Canonical Integration Gate)
- TLS termination at ALB/API Gateway; WAF + rate limiting on `/authToken` and `/logistics/events/{endpoint_id}`.
- Replace `LocalReferenceStore` / `PersistentShipmentRepository` / `LocalReconciliationStore` with PostgreSQL repositories and distributed leases (`pg_advisory_xact_lock` / fenced DB leases).
- Store downloaded label PDFs in private encrypted S3 bucket with short-lived authenticated admin/warehouse access only.
