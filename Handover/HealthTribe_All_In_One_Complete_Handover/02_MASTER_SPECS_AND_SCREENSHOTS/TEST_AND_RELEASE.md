# Verification and release gates

## Evidence
User reported 213 passing tests before hardening, 244 after hardening, 255 after API trail installation on 15 Dec 2026. Package builder must rerun exact allowlisted tests on copied source and record actual output. This is a regression baseline, not measured code coverage or certification. Prior dev-store live exercises (reported during development) include product/inventory read, stock change 10→15→16, order creation/reconciliation, duplicate operation protection, simulated prepaid and custom price, stock deduction/restoration, partial fulfilment, tracking, cancellation, refund/return, webhook signature/processing. All payment examples simulated. Latest independent merchant installation and production integration not proven. Live data intentionally retained; do not restore inventory or delete subscriptions/orders as part of packaging. No live scripts distributed by default because some execute mutations on import.

## E2E plan (backend developer, development store only initially)
| ID | Scenario | Acceptance |
|---|---|---|
| E01 | OAuth invite/install | merchant consent, correct store/scope, secure state, token refresh, no leakage |
| E02 | Cross-partner isolation | wrong store/token/order/incident denied, no external request |
| E03 | Catalogue/location mapping | exact variants and allowed locations; no auto-publication |
| E04 | Inventory sales on merchant channel | webhook absolute quantity applied once; duplicate/stale/conflict handled |
| E05 | Initial sync and missed event | periodic authoritative reconciliation converges |
| E06 | Checkout | price/rewards/payment/stock checked; insufficient stock safe failure |
| E07 | Order create + replay | same operation one external order; changed payload rejected |
| E08 | Timeout after provider commit | uncertain record, recovery evidence, no blind retry |
| E09 | Cancellation | accepted job pending, final verification, correct stock and refund ownership |
| E10 | Partial shipment | individual shipment IDs, tracking and milestones correlated |
| E11 | Partial refund/return | quantity/amount constraints; cumulative totals and settlement correct |
| E12 | Webhook failures | invalid signature rejected, persisted retries/DLQ and incident audit |
| E13 | Admin roles | cross-partner access denied, role/assignment restrictions enforced |
| E14 | Logging | actual permitted wrong values visible, secrets absent, HTTP 200 business errors identified |
| E15 | Logging unavailable | no duplicate mutation; drop monitoring and missing data explicit |
| E16 | Restart/concurrency | crash after claim, queue restart, distributed lease and token rotation safety |
| E17 | Provider switch | one active route; old work drained/fenced; historical orders continue original provider |
| E18 | Uninstall/revoke | route disabled, credential handling and privacy requests verified |

## Deployment gates (not complete)
Public distribution/app review and independent merchant install; current scope and protected customer data approval; stable HTTPS callback and webhook endpoint; compliance webhooks; Postgres repository and migration review; distributed operation claiming/recovery and token refresh; production payment/refund authorisation, order/financial limits, stock mapping/reconciliation; admin wiring; trail production storage and access policy; load and fault injection tests; data retention, backup, monitoring and rollback. Deploy staging first, verify all scenarios, then explicit production approval. Existing test-mode guards must remain until separate production implementation is reviewed. Do not use old temporary tunnel as stable endpoint. No AWS change in this handover.
