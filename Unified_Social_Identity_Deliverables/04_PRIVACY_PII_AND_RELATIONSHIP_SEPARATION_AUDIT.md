# Privacy, PII & Relationship Separation Audit Report

## 1. Authoritative Boundary Enforcement
- **Follow (`user_relationships`) vs Buddy (`public.buddies`):** Confirmed independent on both backend (`services/social_identity_service.py`, `services/buddy_ping_poke_service.py`) and Flutter (`SocialRelationshipState`, `SocialRelationshipActionBar`). Following a user NEVER grants Buddy status, Ping invitations, Poke habit nudges, habit visibility, or `FRIENDS` visibility.
- **No Mascot Substitutions for User Photos:** `SocialUserAvatar` uses `AuthenticatedCachedImage` and falls back only to crisp initials or neutral `Icons.person_rounded` silhouette.

## 2. Backend Privacy & Side-Effect Fixes Closed
1. **`routers/tribes.py` & `schemas/models.py` (`MemberInfo`):** Stripped `email` and `metadata` PII; filtered deleted/deactivated/blocked users; resolved authenticated `avatarUrl` and `@publicId`.
2. **`routers/experts.py`:** Removed `email` field from `get_expert_detail`; resolved safe `avatar_url`; attached `public_id` & `is_verified: True`.
3. **`routers/stories.py`:** Removed `email` column selection and fallback in `authorName`; serialized `taggedUsers` and `isAuthorVerified`.
4. **`routers/notifications.py`:** `POST /api/notifications/` rejects forging notifications targeting another `user_id` unless caller has admin role; normalized `actor_avatar_uri`.
5. **`routers/board.py`:** `GET /api/v1/board/{target_user_id}/view` checks bilateral blocks, deleted/deactivated status, and `is_private`.
6. **`routers/users.py`:** Added `"invite"` to `_RESERVED_PUBLIC_IDS`, enforced `404` on deleted/deactivated public profile lookups, returned authentic `username` / `public_id` / `public_user_id` on `/followers` and `/following` while preserving existing `_PUBLIC_PROFILE_FIELDS` compatibility.
7. **`services/buddy_ping_poke_service.py`:** Removed DB `UPDATE` side-effect on GET reads and restored `if cid in blocked_ids: continue` in `search_users_for_buddy`.
8. **`services/leaderboard_engine.py`:** Enforced bilateral block filtering, authenticated `avatar_url`, and `public_user_id`.
9. **`main.py`:** Hardened `/api/debug/admin-check` to `local/dev/test` environments and admin-only callers.
10. **Flutter PII & UI Honesty:** Removed raw `user.id` UUID subtitle in `InviteMembersScreen`, switched `UserProfilePage` sharing to `@public_id`, and kept `InviteBuddyShareSheet.isInternalPeerChatAvailable = false` because no P2P DM endpoint exists.
