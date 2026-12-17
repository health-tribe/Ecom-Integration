# DATABASE MIGRATION INVENTORY

**Target Isolated Database:** `healthtribe_canonical_final_test` (PostgreSQL 17)  
**Verified Base Table Counts:** `public = 233`, `support = 52`, `auth = 1`  
**Currency Config Invariant (`public.currency_configurations`):** `version_number = 1`, `silver_per_gold = 1000`, `paise_per_gold = 100` (`INR 1`), `status = 'EFFECTIVE'`, `is_active = TRUE`

> **Safety Warning:** Do **NOT** run destructive `_down.sql` or `_rollback.sql` migrations against any database containing user or founder UAT data.

---

## 1. Canonical Nutrition, Health & Stage 3 / Commerce Migration SQL (`migrations/sql/`)

| Migration SQL File | Paired Rollback / Down SQL | Purpose / Scope |
|---|---|---|
| `20261217_01_stage3_dynamic_configuration.sql` | `20261217_01_stage3_dynamic_configuration_down.sql` | Stage 3 RBAC, config policies, audit log, notification campaigns, widgets, AI prompt versioning |
| `20261217_01_commerce_integration_m1_core.sql` | `20261217_01_commerce_integration_m1_core_rollback.sql` | Commerce external integration M1 core tables |
| `20261217_02_commerce_integration_m2_orders_inventory.sql` | `20261217_02_commerce_integration_m2_orders_inventory_rollback.sql` | Commerce integration M2 order/inventory state |
| `20261217_03_commerce_integration_m3_webhooks_incidents.sql` | `20261217_03_commerce_integration_m3_webhooks_incidents_rollback.sql` | Commerce integration M3 webhooks & incidents |
| `20261217_04_commerce_integration_m4_trail_schedules.sql` | `20261217_04_commerce_integration_m4_trail_schedules_rollback.sql` | Commerce integration M4 API trail & scheduler leases |
| `20261217_05_canonical_nutrition_health_closure.sql` | `20261217_05_canonical_nutrition_health_closure_down.sql` | Canonical nutrition diary, saved meals, meal plans/versioning, grocery lists, health sync/vitals closure |

---

## 2. Root & Core Domain SQL Migrations (`migrations/` — 27 files)

- `001_ai_inference_user_events.sql`
- `20260826_user_relationships_social_graph.sql`
- `20260907_add_profiles_location.sql`
- `20260930_canonical_user_identity_links.sql`
- `20261005_account_lifecycle.sql`
- `20261017_follow_notification_transition.sql`
- `20261019_01_story_media_intents_staging.sql`
- `20261019_02_story_challenges_audience_staging.sql`
- `20261020_otp_custom_auth_state.sql`
- `20261021_otp_proof_generation.sql`
- `20261022_mobile_provisioning.sql`
- `20261023_rotation_secure_activation.sql`
- `20261023_verified_mobile_identity_rotation.sql`
- `20261024_chia_active_identity_lookup.sql`
- `20261025_chia_alias_aware_activation.sql`
- `20261025_chia_uuidv4_reservation.sql`
- `20261026_chia_activation_attestation_gate.sql`
- `20261026_chia_attestor_issuer_review.sql`
- `20261026_chia_integrated_pending_auth_REVIEW.sql`
- `20261026_chia_integrated_pending_auth_production_REVIEW.sql`
- `20261026_chia_integrated_pending_auth_uat_REVIEW.sql`
- `20261027_apple_review_grant.sql`
- `20261027_apple_review_grant_uat.sql`
- `20261211_story_comment_likes.sql`
- `add_action_status_to_ap_notifications.sql`
- `add_duration_days_migration.sql`
- `board_tables.sql`

*(Additional feature module SQL scripts and Python runners reside under `migrations/sql/` and `migrations/runners/`, including `migrations/uat/run_uat_migrations.py`.)*
