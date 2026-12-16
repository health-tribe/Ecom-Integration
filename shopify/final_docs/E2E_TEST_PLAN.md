# Final end-to-end acceptance matrix
Final stage tests execute real FastAPI routes, shared local repositories, actual Shopify GraphQL translation, encrypted mock OAuth, MockTransport and dummy data. All nine new tests are offline. Live schema/behavior is not established by synthetic responses.

| Journey ID | Scope | Offline evidence | Live / backend gate |
|---|---|---|---|
| 5.01 | Register, OAuth callback, verify, activate | test_full_http_order_journey; original OAuth regression | Actual merchant redirect/scopes and callback configuration |
| 5.02 | Initial and incremental catalogue | full journey; incremental security test; previous checkpoint tests | guarded live read of actual catalogue pages |
| 5.03 | Central SKU mapping | full journey | canonical eligibility repository wiring |
| 5.04 | Central inventory without warehouse | full journey | guarded live stock evidence |
| 5.05 | Optional warehouse and aggregation | warehouse_optional_then_opt_in | actual location and inventory eligibility |
| 5.06 | Signed webhook/cache invalidation/refresh | webhook_scheduler_restart_http | trusted ingress tenant binding and real webhook evidence |
| 5.07 | Order + duplicate prevention | full journey; uncertainty test | explicitly approved dummy create mutation |
| 5.08 | Partial fulfilment and tracking | partial_fulfilment_refund_return_http | existing dummy shipment reads / approved dummy fulfilment event |
| 5.09 | Cancellation | full journey; mock no original-payment refund | approved dummy cancellation/restock + final verification |
| 5.10 | Refund and return | partial_fulfilment_refund_return_http; Phase 4 candidate tests | approved dummy action, verify test gateway and amounts |
| 5.11 | Provider switch / historical route | full journey + uncertain switch using two mock Shopify connections | actual cross-provider switch unavailable until Uniware implemented |
| 5.12 | Timeout/recovery | uncertain_write_never_replayed_after_switch + Phase 3/4 regression | failure simulation in isolated staging; no automatic mutation replay |
| 5.13 | Scheduler restart | webhook_scheduler_restart_http, Phase 4 | production worker lifecycle and distributed fencing |
| 5.14 | Explorer/dashboard | full journey, incremental security, original monitoring tests | backend authorization and attribution coverage |
| 5.15 | Authentication/partner isolation/data leakage | incremental security, denied body test, original regression | production threat model and tenant isolation audit |
| 5.16 | API contracts | OpenAPI test, live probe guard | actual backend HTTP contract and Shopify API version confirmation |

## Final local acceptance
`python final_release.py --build` checks complete source fingerprints, Python 3.9, runs `run_regression.py` in an isolated source-only copy, and generates a ZIP only with exactly 364 passing tests and refreshed dummy evidence. The 355-test baseline is operator-reported; 209 tests (200 available baseline + 9) verified in the container. Missing original 13 test modules are collected from Mac, not reconstructed. Direct `python run_regression.py` remains supported. No unrestricted discovery.

## Live read-only acceptance
From the existing Mac project with .venv activated: `python final_live_read.py --execute`. Existing trusted Mac Keychain helper fingerprint must match; no credentials printed or packaged. Exact allowlist, fixed `earthed-soul.myshopify.com`, requested API 2026-10 checked against response header. Performs own-store client-credentials authentication, shop identity/scopes query, initial and incremental catalogue page, location discovery/detail and inventory read. Optional `--test-order-id 'gid://shopify/Order/<existing-dummy-id>'` checks existing test order ownership before shipment/return reads. The initial order read is needed to verify test flag/reference; do not supply a real order. A SKIP is not PASS for that check. This probe does not prove interactive third-party merchant OAuth in deployment, complete page coverage, actual mutations, or all schema variants. Do not package or share raw live payloads.

## Controlled live dummy mutation gate — not run, requires explicit approval
Before any mutation obtain written approval of exact store, existing dummy SKU, test stock baseline, order/quantity/amount, permitted operation set, test gateway, and desired stock/restock effects. Verify no real customer data/payment/notification and production writes stay disabled. Run approved test creation only, record original route and actual sanitized evidence; repeat same ID to verify idempotency. Verify shipment/read status, cancellation job completion and approved restock with stock before/after. For separate test orders verify delivered quantity, approved test refund/return amounts, NO_RESTOCK where required and no notification. Use existing test-specific protected executor; do not run unrestricted discovery, direct scripts or cleanup/delete dummy resources. Stop on ambiguous response; preserve original route and reconcile. No financial replay. No Uniware mutation test until adapter exists.
