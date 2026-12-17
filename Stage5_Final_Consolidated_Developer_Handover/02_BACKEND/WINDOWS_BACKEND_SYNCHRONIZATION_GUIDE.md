# WINDOWS BACKEND TEAM SYNCHRONIZATION GUIDE

1. Merge `integrate/stage5-final-backend` (`e3af7e2`) delta onto Windows backend (Stage 3 `567b4a3` + `wallet_service.py` `DEFAULT_SILVER_PER_GOLD=1000` `e3af7e2`). Zero changes were made to `connector/`, `repositories/commerce_integration_m1..m4.py`, or `routers/commerce_shopify.py`.
2. Verify `shopify/connector/` is on backend `PYTHONPATH` (`main.py` -> `routers/commerce_shopify.py` imports `connector.admin_api`).
3. Untrack committed PII dumps using `migrations/uat/remediate_tracked_pii_backups.ps1` before release packaging.
4. Mount Customer Support (`customer_support/`) in strict fail-closed production mode using `02_BACKEND/adapters/canonical_support_router_mount_and_adapters.py` (`require_sla=True`, `allow_isolated_reference_mode=False`) and `0001_create_support_schema_up.sql`, plus connect Account Deletion Erasure Hold (`GET /api/v1/support/admin/customers/{id}/erasure-hold`) and Engagement Suppression (`GET /api/v1/support/customer/suppression-summary`).
5. Upcoming canonical backend sprints: `/api/hydration/*`, `/api/running/sessions/chunk-upload` (>20k GPS pts), `/api/live-activities/push-token` + order-delivery APNs pushes, `/api/social/ping` buddy nudge push, and Stage 3 widget enum expansion (`klik_yap_quick`, `personalized_suggestion`).
