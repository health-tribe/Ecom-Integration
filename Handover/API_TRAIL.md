# API Transaction Trail

Actual implementation `connector/api_trail.py`: `LocalTrail`, `TrailTransport`, `TrailMiddleware`, `trace_context`, `payload`, `sanitize`. Opt-in, provider-oriented prototype; the middleware covers integration admin, webhook and OAuth routes, not the entire FastAPI app. Outbound Shopify GraphQL body fields use allowlist filtering. Authentication and other outbound endpoints are metadata only. One transport record per attempt; no explicit attempt-number field. Static GraphQL documents retained only for matching trusted hashes; others retain hash/name. No unrestricted raw JSON, no full headers, no arbitrary messages or personally identifying shipping data. Values such as quantity `"two"` are retained when allowed. Unknown fields counted and excluded; oversized (>256 KiB) and non-JSON payloads explicitly omitted. Free-text errors omitted; field/code/path retained if approved. Inspect allowlist for missing business fields and sensitive values disguised in approved keys; not a formal DLP solution.

Local usage (synthetic/local configuration):
```python
from connector.api_trail import LocalTrail, TrailMiddleware, trace_context
from connector.client import ShopifyClient
trail = LocalTrail('/private/local/path/api_trail.db')
# auth is the previously constructed MerchantOfflineAuth or local test auth
client = ShopifyClient(auth, trail=trail)
# For composed FastAPI ASGI app (if not already wrapped):
app.add_middleware(TrailMiddleware, trail=trail)
# At a trusted application boundary:
with trace_context(correlation_id='TRACE-123', partner_id='P1', order_id='ORDER-123'):
    # call existing service; never generate a real order from this example
    pass
```
Avoid double wrapping the webhook receiver when trail already supplied. Inject trail into MerchantOAuth too. Propagate context at trusted request boundary and persist relationship to order/operation for asynchronous webhooks; current middleware alone does not correlate an arbitrary webhook with prior checkout. Never use client-supplied IDs without validation/ownership checks.

Storage: SQLite searchable columns id, created_at, direction, provider, correlation_id, operation_id, partner_id, endpoint, http_status, duration_ms, outcome, expires_at, payload (GZIP blob). `get(id)` decompresses record; restrict it to internal authorised access. `purge()` deletes expired entries; insertion also deletes expired entries. Defaults 30 days success, 90 days other outcome, 100 MiB compressed payload quota. Retention currently hard-coded in record(); make configurable in production. On quota overflow, entire record can be dropped (including metadata), `dropped` is process-local. SQLite file can remain larger than logical quota; add controlled maintenance. Logging errors are isolated; not guaranteed durable capture of every call. Current transport buffers bodies and is not suitable for streaming/files. Current response outcome classification is HTTP/GraphQL heuristic, not authoritative business outcome. Request/response timestamps not separate explicit columns; duration + start time available. No automatic replay. Do not use as financial ledger.

Production proposal: PostgreSQL indexed metadata with daily/monthly partitions at scale, durable sanitised spool, compressed JSONL batches to private encrypted S3, object index/offset and checksum, asynchronous upload, explicit payload missing/quota state, alert on drops, metrics and controlled retention. Avoid one object per transaction. Keep credentials, passwords, OTPs, health/DNA records and binary uploads out of payloads; enforce field-level policies before persistence, role-based payload access and access audit. Separate commercial/financial audit retention from operational trail. Verify current pricing and India retention/security obligations before release. No production S3/PG implementation supplied.
