# Functional rules — Phase 2C
MON-001: reuse existing stores; no provider network calls or commerce state writes. Monitoring audit is the only intentional write.
MON-002: authorize exact partner membership and canonical partner identity; payload access restricted to technical/super admins; ops/finance see aggregate dashboards.
MON-003: enforce partner predicate in SQL before loading/decompressing a transaction. Do not infer tenant from endpoint path, correlation ID, or arbitrary HTTP headers.
MON-004: exclude expired rows, unattributed rows, explorer traffic and access audits from diagnostic queries and performance counts. Existing retention policies remain unchanged (30d success, 90d non-success).
MON-005: show original stored sanitised request/response capture envelopes; no arbitrary headers, credentials, health information, GraphQL document, or unapproved context. Corrupt or oversized records fail closed.
MON-006: bounded export; metadata by default; explicit payload opt-in; no provider mutation, replay or retry endpoint added.
MON-007: every authorised access attempt is audited before reading; actor and access parameters hashed, no search text or exported payload duplicated; fail closed when audit sink unavailable. Audit outcome ACCESS_ATTEMPT, not a claim of successful read. Middleware captures monitoring traffic metadata-only.
MON-008: success rate = SUCCESS / all scoped retained traffic including redirects, null when denominator zero. Failure summary excludes redirects. These are API-call metrics, not order success metrics.
MON-009: operational metrics are current persisted counts, not time-windowed events. Unwired optional sources explicitly unavailable. Read failure returns 503, not a fabricated zero.
MON-010: webhook counts use verified/active/draining Shopify store ownership; historical draining stores remain visible. Fulfilment counts use normalised partner-scoped lifecycle projections; no tracking numbers returned. Dashboard does not make live health probes.
MON-011: warehouse mapping and aggregation remain optional; no changes to Phase 2B inventory policy, central SKU master, or order mutation gates.
MON-012: preserve Python 3.9 and explicit regression allowlist. No unrestricted discovery.
