# Production readiness — release gate
**Local code handover candidate; NOT approved for production writes.** Passing local tests is necessary but not sufficient. Use explicit evidence and responsible sign-off for each gate.

| Gate | Status at document creation | Owner / action |
|---|---|---|
| 355 previous tests under Python 3.9 | Operator reported PASS | Preserve original allowlist and fingerprints |
| Final full regression under Python 3.9 | Pending Mac acceptance (364 expected) | Run release builder and preserve report |
| Offline cross-module acceptance | PASS: 9 new, combined available 209 | Keep evidence and re-run on Mac |
| Live Shopify read/schema 2026-10 | Not run | Guarded read-only probe; verify any skips and schema errors |
| Dummy live mutations | Not approved/run | Explicit scope approval and controlled runbook |
| Backend repository + PostgreSQL wiring | Pending | Inspect existing schema; reviewed migration and FK/unique constraints |
| Multi-instance locking/fencing | Pending | PostgreSQL distributed leases, claim concurrency and stale dispatch tests |
| Canonical checkout/stock/payment authority | Pending integration | Verify splits, reservations, discounts, shipping, taxes, payment/refund separation |
| Legacy route backfill | Pending data | Verified original connection/reference/ownership; no guessing |
| Complete webhook tenant attribution | Pending design | Trusted per-tenant ingress; HMAC body alone not binding shop header |
| Definitive ambiguous financial reconciliation | Pending evidence | Manual/strong proof; no automatic replay |
| Security & privacy | Targeted tests only | Threat model, TLS/auth/OAuth, raw inbox access, retention, old logs, data leakage, key rotation |
| Worker and retention operations | Pending deployment | Distributed worker lifecycle, SKU enrolment, alerts, backup, compaction |
| Admin workflows | Specification delivered, not implemented | Role-based UI, state validation, monitoring UX |
| Production order execution | Disabled by design | Do not enable without owner approval and all P0 gates |

## Release owner checklist
- [ ] Complete 364/364 local Python 3.9 regression and archive checksum.
- [ ] Live read-only results accepted; all mandatory SKIP/FAIL cases addressed.
- [ ] Controlled dummy write scope explicitly approved and verified end-to-end.
- [ ] Actual backend DB and authentication integration reviewed; migration and rollback tested in staging.
- [ ] Distributed fencing and recovery validated under concurrency/restart.
- [ ] Partner isolation, webhook binding, secrets and PII retention audited.
- [ ] Canonical monetary and fulfilment flows validated; ambiguous financial actions remain blocked.
- [ ] Monitoring, alerting, operator runbooks and Admin screens accepted.
- [ ] Production release owner signs off before any production order execution.
