# Safe Rollback Guide

Every integration layer provides an isolated, low-blast-radius rollback path:

1. **Care Intelligence / Shared ML Kill Switch (Zero Deployment Required):**
   - Keep `CareIntelligenceFeatureFlags.masterEnabled = false` (`healthtribe_care_intelligence/lib/src/configuration/intelligence_config.dart:7`). Zero ML UI, OCR, or CTA inference runs; manual Customer Care flows & backend chat continue unaffected.
2. **Engagement Kill Switch (Zero Deployment Required):**
   - Keep `EngagementCoordinator.isMasterEnabled = false`. All promo scheduling & nudges halt immediately without impacting Customer Support.
3. **Human Support Channel Toggle (Runtime Admin API):**
   - `PUT /api/v1/support/admin/human-channels/CALLBACK_REQUEST` (`{"enabled": false, ...}`) or `LIVE_AGENT_CHAT` (`{"enabled": false, ...}`) halts new channel requests immediately while preserving callback & ticket history.
4. **Automation Kill Switch (Runtime Admin API):**
   - `POST /api/v1/support/admin/automation/rules/global/kill-switch` (`{"enabled": false}`) stops automation rule execution immediately without blocking core ticket/SLA creation, durable `P0` chat escalation recovery, or evidence promotion recovery.
5. **Canonical Wallet Currency Patch Rollback:**
   - `git apply -R canonical_integration_kit/patches/wallet_service_default_1000_silver_per_gold.patch` (preserves historical DB `currency_configurations` rows).
6. **PostgreSQL Support Schema Rollback:**
   - Unmount `support_router` in canonical `main.py`, verify no active traffic, then run `canonical_integration_kit/migrations/0001_drop_support_schema_down.sql` (`DROP SCHEMA support CASCADE` leaves `public.*` tables untouched).
7. **Workspace Snapshots & Protected Assets:**
   - Pre-final reconciliation backup: `backups/pre_final_reconciliation_20261216T150210Z/PRE_FINAL_RECONCILIATION_20261216T150210Z.tar.gz`.
   - Golden QA reference DB untouched: `backups/local_reference_support/support_reference.db` (`SHA-256: 79567fee6d4c6be088f489fd34d0f39aa2a1f4e93e134e8f71f1ab3ecadc219d`).
   - Standalone `shopify/` connector untouched (`281/281` SHA-256 hashes verified).
