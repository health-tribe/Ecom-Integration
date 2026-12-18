# SOCIAL DISCOVERY AND AUTHORITATIVE PUBLIC USER ID REPORT

**Scope:** Unified KliK Consolidation (`rc/unified-social-consolidation-20261218`)  
**Backend:** `canonical_repositories/backend` @ `8ec6a8b` (`routers/users.py`, `routers/buddy_ping_poke.py`, `services/buddy_ping_poke_service.py`)  
**Flutter App:** `canonical_repositories/app` @ `fd84ceb` (`profile_page.dart`, `user_profile_page.dart`, `buddies_screens.dart`)

---

## 1. Authoritative Public User ID (`@public_id` / `public.profiles.username`)

- **Column & Index (`20261218_04_buddy_social_discovery_links.sql`):**
  - Reuses existing `public.profiles.username` as the authoritative public identifier (`public_id`), preserving internal UUID primary keys (`profiles.id` / `auth.users.id`) cleanly without breaking foreign keys or Cognito identity links.
  - Added partial case-insensitive unique index `uq_profiles_username_lower ON public.profiles (lower(username)) WHERE username IS NOT NULL AND btrim(username) <> ''`.
  - Deterministic legacy backfill assigned `ht_<8-hex>` handles cleanly across all `113/113` existing rows in `healthtribe_canonical_final_test` with zero duplicates and zero PII embedded.
- **Validation & Update Endpoints:**
  - `GET /api/buddy/public-id` and `PUT /api/buddy/public-id` (and `username` support on `PUT/PATCH /api/users/profile`): enforces `^[a-z0-9_]{3,24}$`, blocks reserved handles (`admin`, `support`, `system`, `healthtribe`, `invite`, etc.), and rejects collisions with HTTP `409`.
- **UI Visibility & Copy/Share:**
  - Own [profile_page.dart](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app/lib/features/profile/presentation/screens/profile_page.dart) displays `@public_id` with one-tap **Copy ID** (`Clipboard.setData`) and **Invite Buddy** button (`InviteBuddyShareSheet.show`).
  - Public [user_profile_page.dart](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app/lib/features/profile/user_profile_page.dart) displays `@public_id` with one-tap copy alongside `Follow` and independent Buddy controls (`Add Buddy`, `Request sent · Cancel`, `Accept / Decline`, `Buddies ✓ · Ping`, `Remove`).

## 2. Privacy-Safe Search & Lookup Contracts

| Endpoint | Input | Access & Filtering Rules | Private Data Protection |
|---|---|---|---|
| `GET /api/buddy/search?q=` | `@public_id`, exact handle, UUID, or display name (`>= 2` chars) | Honors `is_hidden_from_search = false`, `is_deactivated = false`, `is_deleted = false`, mutual `user_blocks`, and `search_rate_limit_per_minute` (`429`); orders exact `@username` matches first | Exposes only `id`, `full_name`, `username`, `public_id`, `avatar_url`, `is_private`, `relationship_status`, `request_id`, `is_following`, `follow_status`. Never exposes `mobile_no`, `email`, Cognito `sub`, weights, or health metrics |
| `GET /api/buddy/lookup/{public_id}` | Exact `@handle` / `public_id` | Blocks deactivated/deleted/blocked accounts (`403`/`404`) | Same minimal public projection |
| `GET /api/users/by-handle/{public_id}` | Web/App link `/user/{handle}` target | Enforces `user_blocks`, `is_deactivated`, `is_deleted` before hydrating | Filtered strictly through `_PUBLIC_PROFILE_FIELDS`; enriches `buddy_status` independently of `follow_status` |

## 3. Follow vs Buddy Strict Separation

- Following a user (`public.user_relationships` / `public.user_follows`) never grants Buddy status, Ping eligibility, Poke habit access, Trek photo-tag permission, or private health data access.
- Removed legacy `public.user_relationships` fallback inside `canonical_repositories/backend/repositories/trek.py:list_accepted_buddy_rows()` so Trek exclusively honors `public.buddies` (`status = 'ACCEPTED'`) via Agent 3's `buddy_ping_poke_service.list_accepted_buddies()`.
- Verified end-to-end by PG17 tests (`test_public_id_search_privacy_and_follow_separation` and `social_discovery_invite_test.dart`).
