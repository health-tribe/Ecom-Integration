# Phase 6 Shared API Contract — Backend to Flutter (Agent A) & Web Admin (Agent C)

**Authoritative Writer:** Agent B (Canonical Backend)  
**Contract Version:** `2.0.0` (Security, Attribution & Contract Closure)  
**Baseline:** `integrate/canonical-full-stack-closure` (`378ee5faf987f3c05472733107ea18e137638640`, tag `rc/final-application-consolidation-20261218`)

## Key Contract Files
- Authoritative Schema & Rules: [SHARED_PHASE6_API_CONTRACT.json](file:///Users/nirmalapanchole/health-tribe-integrations/phase6_contracts/SHARED_PHASE6_API_CONTRACT.json)
- Breaking Alignment Notice for Agent A & Agent C: [CONTRACT_CLOSURE_AND_BREAKING_CHANGES_FOR_AGENTS_A_AND_C.md](file:///Users/nirmalapanchole/health-tribe-integrations/phase6_contracts/CONTRACT_CLOSURE_AND_BREAKING_CHANGES_FOR_AGENTS_A_AND_C.md)
- Sample Fixtures: [fixtures/](file:///Users/nirmalapanchole/health-tribe-integrations/phase6_contracts/fixtures/)

## Customer Endpoints
- `GET /api/recommendations/config` — Runtime recommendation configuration, uppercase placement flags (default disabled), caps, consent state, and support suppression flag.
- `POST /api/recommendations/context` — Layered contextual recommendation pipeline with revalidated idempotency replay (cannot bypass kill switches, consent withdrawal, complaints, exclusions, expiry, or stock/eligibility changes) and pure `organic_score`.
- `POST /api/recommendations/events` — Deduplicated telemetry enforcing strict allowlisted `metadata`, authoritative server-derived attribution, cart/order line-item verification, `PAYMENT_CAPTURED` status check, and 7-day attribution window.

## Admin Namespace (`/api/admin/stage3/recommendations`)
- Permissions: Singular `stage3.recommendation.{view,draft,approve,publish,rollback,kill_switch}` + `stage3.audit.view`.
- Simulation (`POST /simulate`): Strictly synthetic-only (`user_id` forbidden with HTTP 422).
- Partner Analytics (`GET /analytics`): Denied with `403 PARTNER_ANALYTICS_SCOPING_UNAVAILABLE` for partner/seller actors until partner-to-brand ACLs exist.
- Export (`GET /analytics/export`) and Reject (`POST /policies/{id}/reject`): Unavailable (`404`).
