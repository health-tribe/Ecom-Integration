# Backend Migration & Rollback Verification

## Migration File
- **UP:** `canonical_repositories/backend/migrations/sql/20261218_07_unified_social_identity.sql`
- **DOWN:** `canonical_repositories/backend/migrations/sql/20261218_07_unified_social_identity_down.sql`

## Schema Changes (Additive & Idempotent)
1. Extends `public.profiles` with:
   - `profile_type` (`TEXT DEFAULT 'member'`)
   - `is_verified` (`BOOLEAN DEFAULT false`)
   - `verified_badge_label` (`TEXT`)
   - `bio` (`TEXT`)
2. Backfills `is_verified` / `profile_type = 'verified_expert'` cleanly for existing verified/active experts without overwriting user handles.
3. Adds trigram/prefix-friendly search indexes for `profiles` (`public_id`, `username`, `full_name`) respecting privacy flags.
4. Creates `public.story_user_tags` (`story_id`, `tagged_user_id`, `tagged_by_user_id`, `tag_source`, `created_at`) for permissioned `@mention`, Run, and Trek story tagging.

## Verification Against Isolated PostgreSQL (`healthtribe_phase6_final_integration_test`)
Executed `psql` `UP -> DOWN -> UP` sequence against `postgresql://nirmalapanchole@localhost:5432/healthtribe_phase6_final_integration_test`:
- All `UP`, `DOWN`, and `UP` executions completed with exit code `0`.
- Live FastAPI server on `:8892` serves `/api/social/*`, `/api/tribes/*`, `/api/challenges`, and `/api/stories` directly against this migrated schema.
