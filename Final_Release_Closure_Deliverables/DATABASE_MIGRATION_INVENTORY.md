# DATABASE MIGRATION INVENTORY

**Target Local Database:** `healthtribe_canonical_final_test` (PostgreSQL 17)  
**Verified Table Counts:** `public = 233`, `support = 52`, `auth = 1`  
**Currency Invariant (`public.currency_configurations`):** `version_number = 1`, `silver_per_gold = 1000`, `paise_per_gold = 100` (`INR 1`), `status = 'EFFECTIVE'`, `is_active = TRUE`

> **Safety Rule:** Never run destructive `_down.sql` or `_rollback.sql` scripts on databases with live or founder UAT data. Also note `test_commerce_integration_m1_schema.py` rollback requires rolling back M4->M3->M2->M1 in reverse dependency order (`DependentObjectsStillExist` if M1 rollback runs while M2..M4 remain).

---

## 1. Included Canonical Closure Migration Scripts (`migrations/`)

- `20261217_05_canonical_nutrition_health_closure.sql`
- `20261217_05_canonical_nutrition_health_closure_down.sql`

## 2. Complete Canonical Backend SQL Inventory

- **Stage 3 & Commerce M1–M4 + Closure (`migrations/sql/` 20261217 series):** `20261217_01_stage3_dynamic_configuration.sql` (+ `_down.sql`), `20261217_01_commerce_integration_m1_core.sql` .. `20261217_04_commerce_integration_m4_trail_schedules.sql` (+ `_rollback.sql`), `20261217_05_canonical_nutrition_health_closure.sql` (+ `_down.sql`).
- **Root Auth, Social, Notification & Challenge SQL (`migrations/` 27 files):** `001_ai_inference_user_events.sql`, `20260826_user_relationships_social_graph.sql`, `20260907_add_profiles_location.sql`, `20260930_canonical_user_identity_links.sql`, `20261005_account_lifecycle.sql`, `20261017_follow_notification_transition.sql`, `20261019_01..02_story_*.sql`, `20261020..20261027_otp/chia/apple_*.sql`, `20261211_story_comment_likes.sql`, `add_action_status_to_ap_notifications.sql`, `add_duration_days_migration.sql`, `board_tables.sql`.
- **Support Kit (`support.*`, 52 tables):** Applied via `0001_create_support_schema_up.sql` (incl. `event_outbox`, `tickets`, `callback_requests`, `sla_instances`, etc.).
- **Missing External Schema:** `public.moderation_content_state` (Moderation v5 SQL not yet shipped in canonical migrations).
