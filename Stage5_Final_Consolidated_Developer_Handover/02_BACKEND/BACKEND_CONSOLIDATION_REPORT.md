# BACKEND CONSOLIDATION & DATABASE CLOSURE REPORT

- **Branch / Commit:** `integrate/stage5-final-backend` @ `e3af7e2b709adaacbd90df7d0d2fb7d5d4cd2b4e` (base `local-testing` @ `e0ccb61`).
- **Consolidated Changes:**
  1. Stage 3 Dynamic Config (`567b4a3`): `core/stage3_rbac.py`, `schemas/stage3_config.py`, `services/stage3_config_service.py`, `routers/stage3_admin.py`, `routers/stage3_config.py`, hardened `routers/notifications.py` (`POST /api/push/register` advisory-locked + `DELETE /api/push/unregister?token=...`), `routers/users.py` (dual-inbox `source_table` & `read` fix), `main.py`, and reversible `20261217_01_stage3_dynamic_configuration.sql` + `_down.sql`.
  2. Wallet Currency Fallback Fix (`e3af7e2`): `services/wallet_service.py` `DEFAULT_SILVER_PER_GOLD` updated from `100` -> `1000` (`1 Gold = 1,000 Silver = INR 1`), preserving explicit historical conversion versions and verified by `canonical_integration_kit/patches/wallet_currency_contract_test.py`.
- **Important Deployment / Import Finding:**
  - `routers/commerce_shopify.py` imports `connector.admin_api` which resides in sibling folder `shopify/connector/` (`PYTHONPATH` must include `shopify/` unless merged into the Windows monolith tree).
  - Pre-existing PII SQL backups (`database_backup.sql`, `scripts/restore/database_backup.sql`, `backups/media_migration_manifest_20261203.json`) remain excluded from Stage 5 diffs and handover packages (`migrations/uat/remediate_tracked_pii_backups.ps1`).
- **Unified API Registry:** `02_BACKEND/UNIFIED_API_CONTRACT_REGISTRY.json` documents `991` canonical FastAPI operations (`792` unique paths), `189` Customer Support operations (`162` unique paths, `PENDING_WINDOWS_BACKEND_SYNC`), `2` extra QA-only ops, and `4` proposed/deferred API groups.
