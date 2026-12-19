# Migration Collision & Collision-Free Integration Ordering Plan

## 1. Confirmed Collisions & Missing DDL

1. **`20261219_05` Collision:**
   - Agent 2 branch adds: `migrations/sql/20261219_05_story_reactions_closure.sql` + `_down.sql`
   - Canonical RC4 already occupies: `canonical_repositories/backend/migrations/sql/20261219_05_rc4_recovery_and_provenance_immutability.sql`
   - Canonical RC3 (`20261219_04_p0_rc3_refund_fencing_and_provenance_hardening.sql`) and RC4 (`05`) are absent from `health-tribe-social-review/backend/migrations/sql/` (branched from earlier RC `589c8ff`).
2. **OMS H1 Slot `06` Reservation:**
   - `uniware_shiprocket/docs/DATABASE_MIGRATION_REVIEW.md` explicitly reserves `20261219_06_unified_oms_logistics.sql`.
3. **Existing `20261218_03` Pre-Baseline Collision:**
   - `health-tribe-social-review/backend/migrations/sql/` contains both `20261218_03_buddy_ping_poke_closure.sql` and `20261218_03_trek_full_stack.sql`.
4. **Missing Moderation v5 DDL:**
   - Neither `health-tribe-social-review/backend/migrations/sql/` nor `healthtribe_social_validation_test` contains Moderation v5 core tables (`moderation_categories`, `moderation_target_types`, `moderation_reports`, `moderation_cases`, `moderation_strikes`, `moderation_strike_batches`, `moderation_strike_content`, `moderation_user_state`, `moderation_appeals`, `moderation_audit_log`, `moderation_outbox`, etc.), causing `/api/moderation/reports` to fail with `500 UndefinedTable`.

## 2. Recommended Collision-Free Integration Sequence

| Order | Filename | Owner / Source | Notes / Required Hardening |
| :--- | :--- | :--- | :--- |
| 1 | `20261219_04_p0_rc3_refund_fencing_and_provenance_hardening.sql` | Canonical RC3 | Already merged in canonical RC3/RC4. |
| 2 | `20261219_05_rc4_recovery_and_provenance_immutability.sql` | Canonical RC4 | Occupies slot `05`. |
| 3 | `20261219_06_unified_oms_logistics.sql` | OMS H1 | Reserved in `DATABASE_MIGRATION_REVIEW.md`. |
| 4 | `20261219_07_story_reactions_closure.sql` | Social Closure | Re-numbered from `05`; add `CHECK (clap_count >= 0)` & `CHECK (biceps_count >= 0)`; normalize alias rows in backfill (resolve `user_id` via `user_identity_links` instead of dropping non-`profiles` aliases); add `ap_notifications(user_id, created_at DESC)` index & `pg_trgm` GIN indexes; guard `_down.sql` against dropping tables/columns with live rows. |
| 5 | `20261219_08_moderation_v5_core.sql` | Moderation v5 | Land full v5 DDL + categories/target types seeds + grants + guarded `_down.sql` so B2 moderation & comment reporting can run without `500 UndefinedTable`. |
