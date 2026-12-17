# Health Tribe integration v1.1.0 — final local release candidate
Date: 15 December 2026. Standalone project `~/health-tribe-integrations/shopify`; Python 3.9, FastAPI, HTTPX, local SQLite, Shopify Admin API 2026-10. Existing Earthed Backend Sync development store `earthed-soul.myshopify.com` is preserved. No backend, Flutter, AWS or production DB changes.

## Accepted baseline (operator reported)
Phase 1: 255; 2A: 277; 2B: 303; 2C: 326; Phase 3 (formerly 3A): 339; Phase 4: 355. Final local candidate adds nine cross-module acceptance tests (expected total 364); 209/209 available tests executed in Python 3.13.5 here, with Python 3.9 grammar checks. Thirteen original modules containing 155 tests remain Mac-only and must run via the protected allowlist. No production readiness claim.

## Architecture invariants
- Existing canonical partner, product, SKU, warehouse, checkout, approval and payment authorities remain in Health Tribe. No duplicated master registry.
- One active integration connection per partner; Shopify or future Uniware. Old connections drain historical orders; no rerouting ambiguous dispatches. Uniware adapter and direct 3PL connector out of scope.
- CENTRAL inventory default; warehouse mapping, aggregation, and provider-specific allocation independent and opt-in. External stock is evidence, not a reservation.
- Production writes disabled; only explicitly approved dummy test writes and test payment gateway supported. Customer refunds and settlements belong to Health Tribe.
- Python 3.9-compatible annotations, explicit regression allowlist only. No live scripts from this project may be discovered by unrestricted pytest.
- Final stage combines offline acceptance, guarded optional live read-only probe, integration handover, and complete source ZIP built on the Mac after 364 tests pass. Live mutation tests remain a separate approval gate, not performed by the installer or release builder.

## Final-stage deltas
`connector/api_trail.py`: classify root UNCERTAIN business status as BUSINESS_ERROR even when HTTP status is 200; unauthorised/unattributed Admin payloads are metadata only. `test_final_stage.py`: shared-repository HTTP acceptance with actual Shopify adapters and synthetic MockTransport. `final_live_read.py`: exact query allowlist, development-store host lock, confirmed API version, no secret output. `final_release.py`: source fingerprints, isolated full allowlisted regression, runtime inventory, immutable ZIP manifest. Prior phase documentation remains unchanged as historical evidence; this directory supersedes earlier pending regression counts based on operator reports.

## Combined Host Continuation Note (2026-12-17)
Shopify Admin API `2026-10`, existing `shopify/` connectors, and webhook contracts were preserved unmodified during the Flutter Customer Care (17/17 host entrypoints) and Web Admin plugin continuation phase (verified via `shopify/test_*.py` 40/40 + `E2E-27` webhook HMAC/replay check).
