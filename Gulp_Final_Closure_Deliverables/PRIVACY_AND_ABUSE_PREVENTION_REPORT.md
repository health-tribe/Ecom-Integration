# PRIVACY, SECURITY AND ABUSE PREVENTION REPORT

**Modules Covered:** Social Search, Public User IDs, Buddy Requests, Shareable Invite Links, Landing Page, Ping, Poke, and Trek Pin Tagging

---

## 1. Search, Profile & Enumeration Controls

- **Public Handle Normalization & Collision Lock:** Case-insensitive unique index (`uq_profiles_username_lower`), regex `^[a-z0-9_]{3,24}$`, reserved keyword blocklist, HTTP `409` conflict guard.
- **Search Minimum & Enumeration Rate Limits:** Queries `< 2` characters rejected (`422`); `search_rate_limit_per_minute` (`30`/min default) enforced and logged as `RATE_LIMIT_VIOLATION` -> HTTP `429`.
- **Discoverability & Deleted Accounts:** Excludes `is_hidden_from_search = true`, `is_deactivated = true`, `is_deleted = true`, and mutually blocked accounts (`public.user_blocks`).
- **Strict Field Allowlisting:** Search, lookup, invite resolution, landing HTML, and `/api/users/by-handle/{public_id}` never expose `mobile_no`, `email`, Cognito subs, weights, BMI, diet logs, or GPS routes.

## 2. Invitation Link & Relationship Protections

- **Opaque Cryptographic Tokens + SHA-256 Storage:** Tokens carry zero embedded user IDs (`secrets.token_urlsafe(24)`); landing HTML escapes all rendered fields via `html.escape` against XSS.
- **Self-Invitation, Expiry, Revocation & Capacity Locks:**
  - Opening your own link reports `is_self = true`; redeeming returns HTTP `400`.
  - Expired or owner/Admin-revoked links fail closed with HTTP `410`.
  - Concurrent link redemptions lock `buddy_invite_links` (`FOR UPDATE`), preventing race over-uses above `max_uses` and guaranteeing idempotency on `public.buddies`.
- **No Auto-Accept on Link Open:** Opening or resolving an invite displays inviter preview only; recipient must explicitly tap **Send Buddy Request** (creating `PENDING`) or **Accept** an existing incoming request.

## 3. Block, Abuse Reporting & Account Teardown

- **Instant Cross-Feature Block Cascade:** Blocking a user via `POST /api/buddy/{id}/block` inserts `public.user_blocks`, terminates active `PENDING`/`ACCEPTED` `public.buddies` rows (`BLOCKED`), deletes `buddy_consent_preferences`, cancels active `ping_invitations` and `buddy_habit_sharing_requests`, hides blocked profiles from search/invitations (`BLOCKED` status on link resolve / `403` on redeem), and suppresses notifications.
- **Abuse Reporting Contexts:** `buddy_moderation_reports` accepts `buddy_request`, `ping`, `poke`, `search`, `profile`, and `invite_link`.
- **Account Switch & Logout Teardown (`AuthSessionCleanupCoordinator`):** Calls `BuddyPingPokeService.clearForAccountTeardown()` and `clearPendingInviteToken()` inside epoch-fenced teardown so pending invite tokens, cached buddy lists, and notification schedules (`[650000..650999]` Gulp + `[660000..660999]` Buddy) never leak across accounts.

## 4. Feature-Boundary Consent Gates

- **Follow != Buddy:** Verified across `/api/buddy/list`, `/api/v1/trek/buddies/accepted`, `/api/poke/eligible`, and `UserProfilePage`.
- **Ping after Buddy Acceptance:** Controlled by per-buddy `allow_activity_invitations` (`true` by default upon mutual Buddy acceptance).
- **Trek Invitations via Canonical Ping Engine:** `/api/v1/trek/invitations` and Flutter `TrekBuddyAdapter` both delegate directly to Agent 3's Ping engine (`category_code: "trek"`).
- **Poke Restricted Until Mutual Habit Consent:** Requires both accepted Buddy status and explicit mutual opt-in (`allow_habit_nudges` + shared habit scopes).
- **Trek Photo Tagging Consent:** `trek_pin_buddies` creates `PENDING` tags hidden from shared previews until explicitly approved via `POST /api/v1/trek/pins/{pin_id}/buddies/respond`.
