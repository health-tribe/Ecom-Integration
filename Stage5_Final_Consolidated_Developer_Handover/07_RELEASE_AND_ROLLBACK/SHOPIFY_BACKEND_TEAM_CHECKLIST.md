# SHOPIFY BACKEND TEAM HANDOVER CHECKLIST

- [ ] Pull Stage 3 + Wallet 1000:1 fallback changes from `integrate/stage5-final-backend` (`e3af7e2`) cleanly without reverting Shopify M1–M4 (`local-testing` `e0ccb61`).
- [ ] Ensure `shopify/connector/` is importable on default backend `PYTHONPATH` in ECS/Docker containers.
- [ ] Execute `migrations/uat/remediate_tracked_pii_backups.ps1` before tagging release branches.
- [ ] Mount `customer_support/` with `0001_create_support_schema_up.sql` & `canonical_support_router_mount_and_adapters.py` (`allow_isolated_reference_mode=False`).
- [ ] Schedule canonical APIs for `/api/hydration/*`, long-run GPS chunk upload, `/api/live-activities/push-token`, and `/api/social/ping`.
