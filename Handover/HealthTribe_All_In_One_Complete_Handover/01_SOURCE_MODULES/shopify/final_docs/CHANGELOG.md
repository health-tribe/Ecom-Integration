# Changelog — final stage / v1.1.0 candidate
- Preserve Phase 4 operator-validated 355-test baseline and all 51 routes.
- Add 9 offline end-to-end HTTP and transport guard tests, including real adapter mock order creation, historical routing, partial fulfilment, refund/return, warehouse opt-in, webhook/scheduler restart and auth isolation.
- Fix transaction outcome for HTTP 200 root `UNCERTAIN`: classify BUSINESS_ERROR. Restrict unbound/denied Admin captures to metadata only.
- Generate actual offline sanitized HTTP/transport fixtures and OpenAPI for both applications.
- Add explicit guarded read-only live Shopify probe (fixed store, exact reviewed queries, version confirmation, credentials never output). No live execution performed here.
- Add complete local source packaging with protected fingerprints, isolated full regression and ZIP checksum; generate final Mac acceptance evidence only after actual pass.
- Consolidate final handover, PostgreSQL design, Admin workflow, backend contract, test plan, and production gates; no production deployment or schema migration. Live mutation approval, canonical backend integration and unresolved production blockers remain open.
