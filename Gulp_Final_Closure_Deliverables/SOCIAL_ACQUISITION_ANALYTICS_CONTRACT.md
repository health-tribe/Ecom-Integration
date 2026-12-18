# SOCIAL ACQUISITION AND FUNNEL ANALYTICS CONTRACT

**Storage Table:** `public.buddy_invite_events` (`20261218_04_buddy_social_discovery_links.sql`)  
**Admin Reporting Endpoint:** `GET /api/admin/stage3/buddy-ping-poke/reports` (`invite_funnel_metrics`, `recent_invite_links`)  
**Admin UI:** `canonical_repositories/admin/src/components/admin/stage3/Stage3BuddyPingPokePanel.tsx`

---

## 1. Funnel Events & Semantics

| Event (`buddy_invite_events.event_type`) | Trigger Point | Distinct Guarantee | Financial Policy |
|---|---|---|---|
| `LINK_GENERATED` | Authenticated `POST /api/buddy/invites/link` | Counts generated tokens only | **0 coins / XP / Silver / Gold** |
| `LINK_OPENED` | `GET /api/buddy/invites/resolve/{token}` or `GET /invite/buddy/{token}` | Captures link opens (`platform`: ios/android/web/unknown) | Non-monetary metric |
| `DOWNLOAD_CTA_CLICKED` | `POST /api/buddy/invites/public/{token}/download-click` from App Store / Play Store CTA on web landing | Strictly separated from verified store installation or signup | Never triggers reward or signup credit |
| `SIGNUP_ATTRIBUTED` | `POST /api/buddy/invites/{token}/redeem` with `signup_attributed: true` (via recovered link or post-install invite code entry) | Recorded only after verified account auth + explicit redemption | Zero referral payout (`rewards_enabled: false` locked) |
| `BUDDY_REQUEST_CREATED` | `POST /api/buddy/invites/{token}/redeem` creates `PENDING` row in `public.buddies` | Idempotent per link + requester; never auto-accepted | Subject to daily & pending limits |
| `BUDDY_REQUEST_ACCEPTED` | Inviter executes `POST /api/buddy/requests/{id}/respond` (`accept`) | Correlated via `invite_link_id` metadata from `BUDDY_REQUEST_CREATED` | Unlocks Ping only; Poke remains blocked pending mutual consent |

## 2. Privacy & Aggregation Guarantees

- Operational reports return **aggregate funnel counts** and sanitized invite link summaries (`inviter_public_id`, `status`, `use_count`, `max_uses`, `expires_at`) only.
- Raw mobile numbers, email addresses, Cognito sub identifiers, IPs, private notes, health metrics, or GPS coordinates are excluded.
- **Reward Invariant Locked:** `feature_flags.rewards_enabled` is forced `False` by backend (`services/buddy_ping_poke_service.py`) and UI (`Stage3BuddyPingPokePanel.tsx`), preserving `1 Gold = 1,000 Silver = INR 1`.
