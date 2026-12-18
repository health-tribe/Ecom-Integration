# Component & API Contract Consolidated Registry

## 1. Authoritative Public Social Identity Contract (Backend & Flutter)

### `PublicSocialProfile`
Returned consistently across `GET /api/social/people/discover`, `GET /api/social/people/search`, `GET /api/social/profiles/{target}`, `GET /api/social/challenges/{challenge_id}/participants`, and mapped inside Flutter (`lib/features/social/models/public_social_profile.dart`) from existing buddy/tribe/participant projections:
- **Core fields:** `user_id`, `public_user_id` (`public_id`, `username`, `handle` with `@`), `display_name`, `avatar_url`, `profile_type` (`member | verified_expert | verified_partner | brand`), `is_verified`, `verified_badge_label`, `is_private`, `personal_tribe_key`, `followers_count`, `following_count`, `bio`.
- **Contextual relationship object (`relationship_state`):** `is_self`, `is_following`, `follow_status` (`NONE | PENDING | ACCEPTED | SELF`), `is_buddy`, `buddy_status` (`NONE | PENDING_SENT | PENDING_RECEIVED | ACCEPTED | SELF`), `buddy_request_id`, `habit_sharing_active`, `ping_eligible`, `poke_eligible`.
- **Permitted actions (`permitted_actions`):** e.g. `follow`, `add_buddy`, `ping`, `poke`, `view_profile`.
- **Strict PII exclusion:** Never contains `email`, `mobile_no`, internal password/token hashes, private health vitals, GPS routes, or private notes.

## 2. Backend Endpoints Added / Updated
Mounted in `canonical_repositories/backend/main.py` via `routers/social.py` (`services/social_identity_service.py`):
- `GET /api/social/people/discover?limit=&offset=&tribe_key=`
- `GET /api/social/people/search?q=&context=&tribe_key=&challenge_id=&page=&limit=` (`q` min length 2)
- `GET /api/social/profiles/{target}` (resolves UUID or `@public_id`; `404` on deleted/deactivated/blocked)
- `GET /api/social/challenges/{challenge_id}/participants?q=&page=&limit=` (returns `total_participants` from authoritative `challenge_counter.current_joined_count`, `remaining_count`, `preview_participants`, `items`, `has_more`)
- `GET /api/social/brands?q=&page=&limit=`
- `GET /api/social/brands/{brand_id_or_slug}`

Extended existing routers while preserving backwards compatibility:
- `routers/stories.py`: accepts `tagged_user_ids` + `tag_source` on story creation, serializes `tagged_users` (`StoryTaggedUser`) and `is_author_verified` on feeds.
- `routers/challenges.py` & `routers/challenges_v1.py`: attaches `participant_previews` / `participantPreviews` and `GET .../participants`.
- `routers/tribes.py`, `routers/experts.py`, `routers/users.py`, `routers/board.py`, `routers/notifications.py`: hardened PII stripping, block enforcement, deleted/deactivated filtering, and authenticated media URL normalization.

## 3. Reusable Flutter UI Components (`lib/features/social/`)
- `SocialUserAvatar` (`widgets/social_user_avatar.dart`): Authenticated image loading via `AuthenticatedCachedImage`, clean initials/neutral silhouette fallback (never replaces user photos with mascots), verified checkmark overlay.
- `VerifiedIdentityBadge` (`widgets/verified_identity_badge.dart`): Verified check badge + tooltip/label for experts & brand partners.
- `SocialFollowButton` / `SocialRelationshipActionBar` (`widgets/social_action_buttons.dart`): Figma `#14AE5C` rounded-`8` Follow / Add Buddy / Pending / Accept controls with independent state tracking and `FittedBox` overflow protection. Primary CTA `SocialPrimaryCtaButton` uses `#14AE5C` and `fontSize: 20`.
- `SocialUserCard` (`widgets/social_user_card.dart`): Compact discovery card matching Figma `node 11051:13048`.
- `SocialUserRow` (`widgets/social_user_row.dart`): Reusable row across Find Your People "View All", Challenge Participants, Tribe Members, People Picker, and Tagging; suppresses duplicate handle subtitles matching `displayName`.
- `FindYourPeopleCarousel` (`widgets/find_your_people_carousel.dart`): Shared horizontal discovery carousel for `HomePage` and `ProfileSuggestedPeopleSection`.
- `SocialParticipantAvatarStack` (`widgets/social_participant_avatar_stack.dart`): Overlapping 3-face circular stack + authoritative `+remaining joined` count.
- `showChallengeParticipantsSheet` & `showSocialPeoplePickerSheet` (`widgets/social_people_picker_sheet.dart`): Common participant list sheet + single/multi-recipient selector for Ping, Poke, Trek waypoints, Story mentions, and Run selfie tagging.
- `VerifiedBrandProfileScreen` (`screens/verified_brand_profile_screen.dart`): Canonical partner storefront/profile view accessible via `https://healthtribe.co.in/partner/<slug>`.
