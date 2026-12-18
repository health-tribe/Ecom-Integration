# BUDDY INVITATION LINK ARCHITECTURE & SHARE SHEET REPORT

**Canonical Link Structure:** `https://healthtribe.co.in/invite/buddy/{opaque_token}`  
**Custom Scheme Fallback:** `healthtribe://invite/buddy/{opaque_token}`  
**Migrations:** `20261218_04_buddy_social_discovery_links.sql` (`_down.sql` verified)

---

## 1. Security & Token Design

- **Opaque Cryptographic Tokens:** Generated server-side with `secrets.token_urlsafe(24)` (`^[A-Za-z0-9_-]{16,96}$`). Zero user UUIDs, mobile numbers, emails, or PII are embedded in the URL.
- **Hashed Lookup:** Stored with SHA-256 `token_hash` unique index on `public.buddy_invite_links`, `status IN ('ACTIVE', 'REVOKED', 'EXPIRED')`, `max_uses` cap (default `50`), `use_count`, and UTC `expires_at` (default `168` hours / 7 days).
- **Rate Limits & Kill Switches:** Controlled dynamically via Stage 3 Maker-Checker `buddy_ping_poke_policies` (`invite_links_enabled`, `daily_invite_link_limit`, `invite_link_expiry_hours`, `invite_link_max_uses`).
- **Lifecycle & Abuse Enforcement:**
  - `POST /api/buddy/invites/link`: Reuses user's active unexpired link or rotates with `force_regenerate: true` (revoking prior active links safely).
  - `GET /api/buddy/invites/resolve/{opaque_token}`: Optional auth; returns inviter public preview (`full_name`, `public_id`, `avatar_url`), current `status`, `is_self`, and existing `relationship_status`; masks preview when sender/viewer are blocked (`BLOCKED`).
  - `POST /api/buddy/invites/{opaque_token}/redeem`: Requires authentication (`get_current_user`); locks link row `FOR UPDATE`; rejects self-invite (`400`), expired/revoked/maxed links (`410`), and blocked accounts (`403`); returns idempotent `ALREADY_PENDING` / `ALREADY_BUDDIES` on duplicate clicks; otherwise delegates to Agent 3 `send_buddy_request` to create a **`PENDING` Buddy request** (opening/redeeming an invite **never auto-accepts**).
  - `POST /api/buddy/invites/{link_id}/revoke` & `POST /api/admin/stage3/buddy-ping-poke/invite-links/{link_id}/revoke`: Immediate owner or Admin Maker-Checker-role revocation.

## 2. "Invite a Buddy" Share Sheet (Adapted from Founder Reference Screenshot)

Implemented in [invite_buddy_share_sheet.dart](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app/lib/features/buddy_ping_poke/presentation/widgets/invite_buddy_share_sheet.dart):
- Preserves the rounded top sheet (`Radius.circular(28)`), drag pill, `"Invite a Buddy"` title + mint `"Close"` pill, rounded mint summary container (`#EAF4EC`) showing inviter name & `@public_id`, three rounded square channel icons (**WhatsApp**, **Messages**, **Instagram**), and side-by-side mint **"Share link"** and **"Copy link"** action pills.
- **Honest Platform Channel Handling:**
  - **WhatsApp:** Launches `whatsapp://send?text=...` / `https://wa.me/?text=...`, falling back safely to native OS Share Sheet (`Share.share`).
  - **Messages:** Launches `sms:?body=...`, falling back to native OS Share Sheet if unsupported on device.
  - **Instagram:** Checks `canLaunchUrl('instagram://sharesheet?text=...')`; when unsupported on iOS/Android, copies message and opens native OS Share Sheet with honest user feedback rather than faking success.
  - **Send in chat:** Gated cleanly behind `isInternalPeerChatAvailable` (`false` in current codebase because no peer-to-peer user DM exists — never renders a dead or simulated button).
- **Connected Surfaces:** Own [profile_page.dart](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app/lib/features/profile/presentation/screens/profile_page.dart), [buddies_screens.dart](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app/lib/features/buddy_ping_poke/presentation/screens/buddies_screens.dart), [my_buddy_page.dart](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app/lib/features/community/presentation/screens/mybuddy/my_buddy_page.dart) / [friends_share_page.dart](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app/lib/features/community/presentation/screens/mybuddy/friends_share_page.dart), and [trek_detail_screen.dart](file:///Users/nirmalapanchole/health-tribe-integrations/canonical_repositories/app/lib/features/trek/presentation/screens/trek_detail_screen.dart).
