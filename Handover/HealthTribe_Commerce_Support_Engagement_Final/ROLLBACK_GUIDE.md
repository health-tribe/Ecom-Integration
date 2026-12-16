# Safe Rollback Guide

Every integration layer has an isolated, low-blast-radius rollback path:

1. **Engagement Kill Switch (Zero Deployment Required):**
   - Set `EngagementCoordinator.isMasterEnabled = false` (already `false` by default in `lib/core/services/engagement/engagement_coordinator.dart`). All engagement scheduling & nudges cease immediately without affecting Customer Support.
2. **Human Support Channel Toggle (Runtime Admin API):**
   - `PUT /api/v1/support/admin/human-channels/CALLBACK_REQUEST` (`{"enabled": false}`) or `LIVE_AGENT_CHAT` (`{"enabled": false}`) disables channel intake immediately while preserving existing ticket & chat history.
3. **Automation Kill Switch (Runtime Admin API):**
   - `POST /api/v1/support/admin/automation/rules/global/kill-switch` (`{"enabled": false}`) stops automation rule side effects immediately without blocking core ticket/SLA creation or durable evidence promotion recovery.
4. **Canonical Wallet Currency Patch Rollback:**
   - Revert `git apply -R canonical_integration_kit/patches/wallet_service_default_1000_silver_per_gold.patch` on `backend/services/wallet_service.py` (DB `currency_configurations` rows remain unaffected).
5. **PostgreSQL Support Schema Rollback:**
   - Unmount `support_router` in canonical `main.py`, verify no active traffic, then execute `canonical_integration_kit/migrations/0001_drop_support_schema_down.sql` (`DROP SCHEMA support CASCADE` in isolated `support` schema — leaves canonical `public.*` tables untouched).
6. **Workspace Source Restore:**
   - Full verified pre-final source tarball & SHA-256 manifest preserved at `backups/pre_final_20261216T111500Z/PRE_FINAL_SOURCE_20261216T111500Z.tar.gz`.
   - Local reference QA database untouched at `backups/local_reference_support/support_reference.db` (`SHA-256: 79567fee6d4c6be088f489fd34d0f39aa2a1f4e93e134e8f71f1ab3ecadc219d`).
   - Standalone `shopify/` connector untouched (`281/281` SHA-256 hashes verified).
