# Release & Rollback Checklist

## 1. Pre-Release Verification Gates
- [x] Offline M1 + Hardened Uniware/Shiprocket/Routing/Reconciliation/Admin suite: **73 passed, 0 failed** (`shopify/.venv/bin/python -m unittest discover -s uniware_shiprocket/commerce_integrations/tests -t uniware_shiprocket`).
- [x] Unchanged Shopify allowlisted regression: **364 passed, 0 failed** (`cd shopify && .venv/bin/python run_regression.py`).
- [x] Unchanged Customer Support allowlisted regression: **200 passed, 0 failed** (`shopify/.venv/bin/python customer_support/run_support_regression.py`).
- [ ] Canonical backend dependency lock compatibility validated on target backend Python runtime (FastAPI/Starlette/Pydantic versions).
- [ ] Additive PostgreSQL migration `20261219_01_unified_oms_logistics.sql` reviewed and verified `DOWN -> UP -> RE-UP` on disposable PG17 database (`20261219_01_unified_oms_logistics_down.sql`).
- [ ] PostgreSQL repository adapters implemented replacing `LocalReferenceStore`, `PersistentShipmentRepository`, and `LocalReconciliationStore`.
- [ ] Private S3 encrypted label storage & SSRF-safe `load_private_pdf` wired and tested.
- [ ] Admin UI panels mounted inside `canonical_repositories/admin` (`seller/` + `/support-admin/*`) and E2E verified.
- [ ] Unicommerce Model A onboarding & Shiprocket read-only + synthetic UAT certified.
- [ ] Feature flags (`HT_UNIWARE_ENABLED=0`, `HT_SHIPROCKET_WRITES_ENABLED=0`, `HT_SHIPROCKET_COD_ENABLED=0`) verified OFF by default on deploy.

## 2. Rollout Strategy
1. Deploy PostgreSQL migration (`20261219_01_unified_oms_logistics.sql`) with all provider feature flags OFF.
2. Deploy canonical backend routers & workers; verify `/openapi.json` contract and existing Shopify/Support smoke checks.
3. Enable read-only Shiprocket verification (`get_pickup_locations`, `serviceability`) for 1 pilot brand.
4. Enable Uniware + Shiprocket forward/tracking flow for 1 pilot brand with `allow_cod=False` and manual pickup approval.
5. Monitor `commerce_integration_api_trail`, `commerce_integration_operations` (`UNCERTAIN` count = 0), and `commerce_integration_logistics_webhooks` lag for 48 hours before onboarding additional brands.

## 3. Rollback Plan
1. **Immediate Runtime Kill Switch**: Set `HT_SHIPROCKET_WRITES_ENABLED=0` and `HT_UNIWARE_ENABLED=0` (halts new mutations without touching historical orders or Shopify).
2. **In-Flight Order Safety**: Historical orders in `commerce_integration_order_routes` and `commerce_integration_packages` retain their pinned route; never delete or overwrite in-flight rows.
3. **Database Rollback** (only if new tables are empty / pre-traffic): Execute `20261219_01_unified_oms_logistics_down.sql`.
