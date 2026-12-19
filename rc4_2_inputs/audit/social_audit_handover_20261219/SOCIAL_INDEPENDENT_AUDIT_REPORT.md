# Health Tribe — Independent Social Backend Logic and Data Integrity Audit Handover

**Audit Target:** `validate/social-closure-20261219` at commit `cd2c73737b5836918e707b0ec620ecb53b76f855` (`/Users/nirmalapanchole/health-tribe-social-review/backend`)  
**Inputs Reviewed:** Agent 2 Closure Handover (`HealthTribe_Social_Closure_Handover_20261219.zip`), Social Validation Kit (`HealthTribe_Social_Local_Validation_Kit.zip`), FigJam board `B4C86YuOYis9tS9psaoQGJ` (`0:1`, `6:1394`, `56:2330`, `57:2364`), exported OpenAPI spec (`local_openapi_8895.json`), canonical repository migration history, OMS migration review (`DATABASE_MIGRATION_REVIEW.md`), PostgreSQL 17 schemas, backend/admin/app source code, and live adversarial reproduction on a disposable DB clone (`healthtribe_audit_disposable_test`, dropped after tests).  
**Mode:** Strictly read-only against Agent 2's branch, canonical repositories, UAT, AWS, and existing databases. No fixes or deployments performed.

---

## 1. Executive Verdict: **NO-GO (Hold Merge / Deployment)**

Agent 2's closure report (`SOCIAL_MODULE_CLOSURE_REPORT.md`) reports all `A01–A15` and `S01–S62` checks passing (`15/15` offline `audit_social.py`, `11/11` `validate_social_live_e2e.py`, `345` pytest passing). Independent audit and live adversarial testing disprove several PASS claims across **data integrity, privacy/authorization, reaction concurrency, moderation persistence, migration ordering, and validation reporting**:

1. **CRITICAL — Story reactions lack row locking (`FOR UPDATE`), miscount canonical/alias rows, and falsely return HTTP `200` `isActive: true` when `story_reactions` is missing.** Concurrent `clap`/`biceps` writes lose counter updates (`3` persisted rows vs `stories.clap_count = 2` observed live), concurrent toggles collide (`6/6` returning `isActive: true`), alias+canonical `story_likes` double-count, `hide_likes = true` leaks counts to non-owners, and dropping `story_reactions` returns `HTTP 200` with `isActive: true` alongside `count: 0, isClapped: false`.
2. **CRITICAL — Moderation v5 DDL is completely absent from `migrations/sql/` and the DB; `STORY_COMMENT` reporting fails closed (`422`), and validation scripts masked resulting `500`s inside PASS groups.** `POST /api/moderation/reports` for a valid non-owner `STORY` target crashes with `500 Internal Server Error` (`UndefinedTable: relation "public.moderation_categories" does not exist`); `validate_social_live_e2e.py` logged the `500` and still recorded `True` for `S15_S35_S49_A11` and `ADMIN_MOD_STAGE3`.
3. **CRITICAL — Migration `20261219_05_story_reactions_closure.sql` collides directly with canonical RC4 (`20261219_05_rc4_recovery_and_provenance_immutability.sql`), while OMS H1 reserves slot `06`, and `20261218_03_buddy_ping_poke_closure.sql` collides with `20261218_03_trek_full_stack.sql`.**
4. **HIGH — Legacy follow and buddy endpoints expose private users' social graphs and bypass `user_blocks` / Stage 3 policy.** `GET /api/users/{user_id}/followers`, `/following`, and `/follow-counts` return `200` unauthenticated and to non-follower strangers for `is_private = true` profiles; `GET /api/users/requests/pending` exposes blocked requesters; `/api/challenges-v2/buddy/*` lets blocked users send buddy requests (`201`) and bypasses consent/policy rules; `trek_service.list_accepted_buddies()` crashes with `KeyError: 'buddy_user_id'`.
5. **HIGH — Habit sharing consent directionality, UTC vs IST boundaries, notification validation, and `search`/`discover` total/ordering/scalability remain broken.** Accepting a habit-sharing request silently enables `allow_habit_nudges = true` on the requester's consent row without confirmation; `GET /api/buddy/list` uses `OR` while `/api/social/profiles/{id}` and `/api/poke/eligible` use `AND`; `search_public_people` `total` shrinks across pages (`116` on page 1 vs `113` on page 6) when later pages contain alias duplicates, lacks a deterministic `id` tie-breaker in `ORDER BY`, and executes sequential `%...%` scans without `pg_trgm`.

---

## 2. Independent Verification Run Summary

* `python3 .../audit_social.py` (against Agent 2's `local_openapi_8895.json`): **15/15 OK** (`0.010s`) — static AST + `MagicMock` check only; does not exercise SQL, concurrency, privacy, or missing-table paths.
* `python3 -m unittest tests.test_stories_friends_graph`: **4/4 OK** (`0.015s`) — offline `FakeCache` unit tests only.
* **Live FastAPI `TestClient` + PostgreSQL 17 adversarial scripts** (`adversarial_social_audit_part1.py`, `adversarial_social_audit_part2.py`) against cloned `healthtribe_audit_disposable_test` (later dropped via `dropdb`): empirically reproduced `200` false success on missing `story_reactions`, concurrent reaction lost counter (`3` DB rows vs `clap_count = 2`), canonical+alias `likesCount = 3` from 2 users, `hide_likes = true` leaking `likesCount: 5`, `allow_memory_tagging = false` ignored on `POST /api/stories/`, `500` on `POST /api/moderation/reports`, `422` on `STORY_COMMENT`, `search` `total` drift (`116 -> 113`), `200` unauthenticated private follower list leaks, `201` blocked request on `/api/challenges-v2/buddy/request`, `KeyError: 'buddy_user_id'` in `trek_service`, notification actor spoofing, and tribe story bypass in `list_same_tribe_stories`.
* **Read-only `psql` inspection** of `healthtribe_social_validation_test`: confirmed schema constraints, missing indexes, missing `pg_trgm`, missing Moderation v5 tables, and **24 orphaned `sc_*` synthetic profile rows** (`3` prefixes x `8` rows) alongside `728 auth.users` vs `194 profiles`.
* Agent 2's claimed `345 pytest` run was **not** executed against `healthtribe_social_validation_test` or `healthtribe_phase6_final_integration_test` so as to keep existing DBs untouched.

---

## 3. Challenge Matrix: A01–A15 & Key S01–S62 Interactions

| ID(s) | Agent 2 Claim | Independent Verdict | Core Challenge Evidence |
| :--- | :--- | :--- | :--- |
| **A01–A05, S01–S05** | PASS | **PARTIAL / CONDITIONALLY BROKEN** | `search_public_people` relies on sequential `%...%` `ILIKE` (no `pg_trgm`); lacks `id` tie-breaker in `ORDER BY`; fails to check `account_lifecycle.status != 'active'`. |
| **A06–A09, S01–S02** | PASS | **FAILED** | `search_public_people` `total` shrinks across pages (`116 -> 113` observed live) when later pages contain alias duplicates; `discover_people(exclude_following=true)` ignores legacy `user_follows`; `list_challenge_participants` loads all participant IDs in memory without filtering `status IN ('ACTIVE','COMPLETED')`. |
| **A10–A12, S24–S29** | PASS | **FAILED** | Reaction endpoint lacks `FOR UPDATE` (lost counter updates & toggle races), counts duplicate alias rows in `story_likes` (`likesCount=3` for 2 canonical users), leaks counts when `hide_likes=true`, and returns `200 isActive:true` with `count:0` if `story_reactions` is absent. |
| **A13–A15, S15, S35, S49** | PASS | **FAILED** | `S35` `500` on `/api/moderation/reports` was masked inside passing groups in `validate_social_live_e2e.py`; Moderation v5 DDL missing; `STORY_COMMENT` fails closed (`422`); Flutter `comments_bottom_sheet` lacks `userId`; blocked actors visible in `/api/users/requests/pending` and `/api/notifications/`. |
| **S06–S13** | PASS / FIXED | **FAILED** | `GET /api/users/{id}/followers`, `/following`, `/follow-counts` leak private profiles' social graphs even unauthenticated (`200`); `get_user_profile_by_handle` & `_buddy_relationship_state` leak psycopg2 connections (missing `closing()`). |
| **S18–S23, S30–S33, S46** | PASS | **FAILED** | `friends` stories accept follower-only (`user_relationships`/`user_follows`) callers despite DB RLS policy enforcing `buddies`-only; `allow_memory_tagging=false` is ignored by `POST /api/stories/`; `toggle-comments`/`toggle-likes` lack idempotent `active` boolean; `list_same_tribe_stories` bypasses `user_mutes` and `moderation_content_state`; `S33` (`toggle-likes`) untested in live E2E. |
| **S38–S58, S62** | PASS | **FAILED** | Legacy `/api/challenges-v2/buddy/*` remains mounted and bypasses `user_blocks` & policies; `respond_habit_sharing_request` mutates requester consent unilaterally; `/api/buddy/list` (`OR`) conflicts with `/api/poke/eligible` (`AND`); Poke uses UTC day instead of IST/recipient TZ; `Ping` accepts past `reschedule_proposed_at` (`2020-01-01`); `trek_service.list_accepted_buddies()` crashes (`KeyError`); `rollback` skips maker-checker. |
| **S59–S61** | PASS | **FAILED** | `POST /api/notifications/` permits self-notification actor forgery (`201`); `PATCH /api/notifications/{id}` accepts arbitrary `action_status`; `_notification_from_row` silently coerces unknown types to `SOCIAL_NUDGE`; `ap_notifications` has no user/created_at index; blocked actors are not filtered; dual endpoints (`/api/notifications/` vs `/api/users/notifications`) diverge. |

---

## 4. Detailed Findings Register

### F-01: Unauthenticated & Non-Follower Social Graph Leak on Private Profiles + Connection Pool Leak
- **Severity:** HIGH
- **Interaction ID:** `S08`, `S09`, `S12`, `A03`
- **File & Line:** `routers/users.py:2881-3150`, `routers/users.py:3364-3378`, `routers/users.py:101-133`, `routers/users.py:1484`
- **API:** `GET /api/users/{user_id}/followers`, `GET /api/users/{user_id}/following`, `GET /api/users/{user_id}/follow-counts` (and `/api/users-v2/...`), `GET /api/users/by-handle/{public_id}`
- **Affected DB Table:** `public.profiles`, `public.user_relationships`, `public.user_follows`, `public.buddies`
- **Reproducible Scenario:** Create private profile `uPriv` (`is_private = true`) with follower `uB`. Call `GET /api/users/{uPriv}/followers` and `GET /api/users/{uPriv}/follow-counts` without auth headers and as non-follower stranger `uC`.
- **Expected Behaviour:** Private users' follower/following lists require authentication and reject non-follower callers (`403`), filtering blocked/deleted/deactivated users. Connection blocks must close connections deterministically.
- **Actual Behaviour:** Both unauthenticated and stranger calls returned **HTTP `200 OK`** exposing `Audit User B` and counts `{"followers_count": 1, "following_count": 1}`. Additionally, `get_user_profile_by_handle` (line 1484) and `_buddy_relationship_state` (line 109) use `with _get_connection() as conn:` without `closing(conn)`, leaking open DB connections, and `_buddy_relationship_state` omits `get_linked_user_ids` and swallows DB exceptions silently.
- **Proposed Minimal Correction:** Enforce `Depends(get_current_user)` plus `is_private` + accepted-follower/self/block guards on `/{user_id}/followers` and `/{user_id}/following`, filter inactive/blocked users, wrap connections in `closing(...)`, and resolve linked IDs in `_buddy_relationship_state`.

### F-02: Blocked Requesters Exposed in Pending Follow Requests
- **Severity:** MEDIUM
- **Interaction ID:** `S06`, `S12`, `S49`
- **File & Line:** `routers/users.py:2593-2675`
- **API:** `GET /api/users/requests/pending` (and `/api/users-v2/requests/pending`)
- **Affected DB Table:** `public.user_relationships`, `public.user_blocks`, `public.profiles`
- **Reproducible Scenario:** User `uA` blocks `uB` while a `PENDING` `user_relationships` row `(uB -> uA)` exists; call `GET /api/users/requests/pending` as `uA`.
- **Expected Behaviour:** Blocked/deleted/deactivated requesters are excluded from pending follow requests.
- **Actual Behaviour:** Returned **HTTP `200 OK`** containing `Audit B2 Blocked`.
- **Proposed Minimal Correction:** Filter out `user_blocks` (bidirectional, linked-ID aware) and inactive profiles when querying pending requests, and delete pending `user_relationships` when blocking.

### F-03: Fail-Open Canonical Identity Lookups & Missing Target Alias Expansion in `user_blocks`
- **Severity:** HIGH
- **Interaction ID:** `A01`, `A03`, `S49`
- **File & Line:** `services/social_identity_service.py:55-69`, `canonical_identity.py:12-54`, `repositories/moderation.py:99-112`
- **API:** `/api/social/*`, `/api/moderation/blocks/*`
- **Affected DB Table:** `public.user_identity_links`, `public.user_blocks`, `public.profiles`
- **Reproducible Scenario:** Legacy `user_blocks` row references a target's alias UUID, or identity lookup raises a transient DB error inside `_resolve_canonical`/`_linked_ids`.
- **Expected Behaviour:** Bidirectional blocks cover all alias/canonical UUIDs, and identity lookup failures fail closed (`503`).
- **Actual Behaviour:** `_resolve_canonical` / `_linked_ids` swallow exceptions and return raw IDs; `get_blocked_candidate_ids` checks canonical IDs without expanding target aliases.
- **Proposed Minimal Correction:** Use strict canonical resolution (`resolve_many_to_canonical_strict` returning `503` on failure) and expand linked IDs on both sides of `user_blocks` checks.

### F-04: Story Tagging Ignores `allow_memory_tagging = false` Consent & Swallows DB Exceptions
- **Severity:** HIGH
- **Interaction ID:** `S20`, `S46`
- **File & Line:** `routers/stories.py:1147-1164`, `services/social_identity_service.py:1332-1391`
- **API:** `POST /api/stories/`
- **Affected DB Table:** `public.story_user_tags`, `public.buddy_consent_preferences`
- **Reproducible Scenario:** Accepted buddies `uA` and `uD` have `buddy_consent_preferences(owner_user_id=uD, buddy_user_id=uA, allow_memory_tagging=false)`. Call `POST /api/stories/` as `uA` with `tagged_user_ids: [uD]`.
- **Expected Behaviour:** Disallow/exclude tags when `allow_memory_tagging = false` and surface persistence failures instead of silently succeeding.
- **Actual Behaviour:** Returned **HTTP `201 Created`** with `taggedUsers` containing `uD`. `save_story_user_tags` only checks `user_blocks` and never inspects `buddy_consent_preferences.allow_memory_tagging`, while `create_story` catches all tag exceptions as warnings.
- **Proposed Minimal Correction:** Enforce `allow_memory_tagging = true` (and accepted-buddy policy) in `save_story_user_tags` and fail cleanly rather than swallowing unexpected persistence errors.

### F-05: `hide_likes = true` Leaks Reaction Counts & `friends` Audience Diverges from RLS Policy
- **Severity:** MEDIUM
- **Interaction ID:** `S19`, `S32`, `S33`, `A11`
- **File & Line:** `routers/stories.py:185-259`, `525-547`, `1299-1304`, `1405-1485`
- **API:** `GET /api/stories/{story_id}`, `GET /api/stories/friends`, `POST /api/stories/{story_id}/toggle-comments`, `POST /api/stories/{story_id}/toggle-likes`
- **Affected DB Table:** `public.stories`, `public.buddies`, `public.user_relationships`, `public.user_follows`
- **Reproducible Scenario:** (1) View a `hide_likes = true` story (`likes_count = 5`) as non-owner `uD`. (2) View a `friends` story as one-way follower `uC` (`user_relationships` only, not in `buddies`).
- **Expected Behaviour:** Hide counts from non-owners when `hide_likes = true`; align `friends` audience with RLS (`buddies` `ACCEPTED` only); support idempotent `active` parameter on settings toggles (`S32`/`S33`).
- **Actual Behaviour:** Non-owner received `isLikesHidden: true, likesCount: 5, reactions: {"like": 5, ...}`. Follower-only `uC` received `200 OK` on `friends` story (`_get_accepted_buddy_ids` unions `buddies`, `user_relationships`, `user_follows`). Toggle routes invert state without optional explicit target boolean.
- **Proposed Minimal Correction:** Redact reaction counts for non-owners when `hide_likes = true`; align `_get_accepted_buddy_ids` to `buddies (ACCEPTED)` (or update RLS & comments intentionally); add optional `active: Optional[bool]` to toggle endpoints.

### F-06: Tribe Story Query & Discover Cache Edge Gaps + Comment Serialization Missing `userId` & Moderation/Block Filters
- **Severity:** HIGH
- **Interaction ID:** `S18`, `S21`, `S35`, `S49`
- **File & Line:** `repositories/tribe_personalisation.py:456-507`, `routers/stories.py:337-386`, `1602-1624`, `healthtribe_cache/stories_discover.py:42-45`, `app/.../comments_bottom_sheet.dart:120-170`
- **API:** `GET /api/stories/discover?tribe_key=...`, `GET /api/stories/discover`, `GET /api/stories/{story_id}`
- **Affected DB Table:** `public.stories`, `public.story_comments`, `public.user_mutes`, `public.moderation_content_state`
- **Reproducible Scenario:** Mute `uC` and set `uC`'s discover story to `SOFT_HIDDEN` in `moderation_content_state`; call `list_same_tribe_stories(viewer_id=uA, archetype_key="super_movers")` and inspect `_comments_for_story_ids`.
- **Expected Behaviour:** Exclude muted/blocked/moderated stories in SQL before `LIMIT/OFFSET` pagination, resolve `s.user_id` aliases, filter blocked/moderated comments, and include `userId` on serialized comments.
- **Actual Behaviour:** `list_same_tribe_stories` returned **3/3 rows** including `fd408773-c74e-4d5a-a0cd-72f122f6c342` (muted + `SOFT_HIDDEN`), leaving Python post-filtering to create short/empty pages; `_comments_for_story_ids` omits block/mute/moderation filtering and `userId`; `discover_stories_page` scans at most `CAPACITY=100` cached items on `page=1`.
- **Proposed Minimal Correction:** Filter `user_blocks` (alias-aware), `user_mutes`, and `moderation_content_state` in `list_same_tribe_stories` and `_comments_for_story_ids` SQL; serialize `userId` in comments; paginate past `CAPACITY` when filtered.

### F-07: `search_public_people` `total` Shrinks Across Pages, Lacks Deterministic Tie-Breaker & Full-Scans Without `pg_trgm`
- **Severity:** HIGH
- **Interaction ID:** `A06`, `A08`, `S01`, `S02`
- **File & Line:** `services/social_identity_service.py:517-700`
- **API:** `GET /api/social/people/search`
- **Affected DB Table:** `public.profiles`, `public.user_identity_links`
- **Reproducible Scenario:** Seed 110 matching users (`followers_count = 5`) plus 3 canonical+alias pairs (`followers_count = 1`, outside first 100 SQL rows) with identical `created_at`. Fetch `page=1` and `page=6`, and run `EXPLAIN (ANALYZE, BUFFERS)`.
- **Expected Behaviour:** Invariant exact `total` (`113`), deterministic ordering with `, id ASC`, `account_lifecycle` status filtering, and `pg_trgm` index usage.
- **Actual Behaviour:** `page=1` returned `total: 116` while `page=6` returned `total: 113`; `ORDER BY followers_count DESC, created_at DESC` has no `id` tie-breaker; `EXPLAIN (ANALYZE, BUFFERS)` runs a `Seq Scan` (`pg_trgm` not installed; B-tree `idx_profiles_full_name_lower` cannot accelerate `%...%`). Deep pagination also executes repeated queries and per-batch connections.
- **Proposed Minimal Correction:** Exclude non-canonical alias rows in SQL/CTE before counting, add `, id ASC` to `ORDER BY`, filter `account_lifecycle`, install `pg_trgm` GIN indexes on `LOWER(full_name)` and `LOWER(username)`.

### F-08: `discover_people(exclude_following=true)` Ignores Legacy `user_follows` & Challenge Participants OOM / Auth Gap
- **Severity:** HIGH
- **Interaction ID:** `A07`, `A09`, `S01`, `S05`
- **File & Line:** `services/social_identity_service.py:703-791`, `896-1048`
- **API:** `GET /api/social/people/discover`, `GET /api/social/challenges/{challenge_id}/participants`
- **Affected DB Table:** `public.user_follows`, `public.user_relationships`, `public.challenge_participants`
- **Reproducible Scenario:** `uPriv` follows `uC` only in `public.user_follows`; call `GET /api/social/people/discover?exclude_following=true` as `uPriv`. Also inspect `list_challenge_participants` for an `ABORTED` user on a private challenge.
- **Expected Behaviour:** Exclude users followed via either `user_relationships` or `user_follows`; require `ACTIVE`/`COMPLETED` status & block checks on private challenge participants; paginate in SQL.
- **Actual Behaviour:** `uC_still_in_discover: true` returned `200`; `list_challenge_participants` does not filter `status IN ('ACTIVE','COMPLETED')` and hydrates all participant IDs into Python memory before slicing.
- **Proposed Minimal Correction:** Add `NOT EXISTS` check on `user_follows` in `discover_people`; add participant status/block checks and SQL `LIMIT/OFFSET` pagination in `list_challenge_participants`.

### F-09: Legacy `/api/challenges-v2/buddy/*` Bypasses Blocks, Policies, Canonicalization & Consent Rows
- **Severity:** HIGH
- **Interaction ID:** `S38`–`S44`, `S49`
- **File & Line:** `routers/challenges.py:741-1060`
- **API:** `GET/POST/PUT/DELETE /api/challenges-v2/buddy*`
- **Affected DB Table:** `public.buddies`, `public.user_blocks`, `public.buddy_consent_preferences`, `public.ping_invitations`
- **Reproducible Scenario:** `uA` blocks `uB` in `user_blocks`; `uB` calls `POST /api/challenges-v2/buddy/request` with `{"buddy_id": "<uA>"}`.
- **Expected Behaviour:** `403` for blocked pairs, policy limits enforced, canonical IDs resolved, consent/pings cleaned on removal.
- **Actual Behaviour:** Returned **HTTP `201 Created`** (`PENDING` buddy request inserted bypassing blocks, policies, and `_ensure_consent_pair`).
- **Proposed Minimal Correction:** Route `/api/challenges-v2/buddy*` through `buddy_ping_poke_service` or return `410 Gone` if retired.

### F-10: Habit Sharing Request Acceptance Mutates Requester's Consent; `buddy/list` (`OR`) Contradicts `poke_eligible` (`AND`)
- **Severity:** HIGH
- **Interaction ID:** `S45`, `S47`, `S57`
- **File & Line:** `services/buddy_ping_poke_service.py:966-970`, `1222-1345`
- **API:** `POST /api/buddy/sharing-requests/{req_id}/respond`, `POST /api/buddy/{buddy_id}/revoke-sharing`, `GET /api/buddy/list`, `GET /api/poke/eligible`
- **Affected DB Table:** `public.buddy_consent_preferences`, `public.buddy_habit_sharing_requests`
- **Reproducible Scenario:** `uA` (`allow_habit_nudges=false`) sends `sharing-request` to `uC`; `uC` accepts. Separately, compare `GET /api/buddy/list` vs `GET /api/social/profiles/{uD}` when `uA=false, uD=true`.
- **Expected Behaviour:** Accepting updates only target's consent row (or preserves requester's revocable consent); `buddy/list`, `social/profiles`, and `poke/eligible` agree on mutual (`AND`) consent; block/buddy checks guard sharing routes.
- **Actual Behaviour:** Accepting updated **both** `(uC, uA)` and `(uA, uC)` to `allow_habit_nudges=true`; with asymmetric consent, `GET /api/buddy/list` reported `mutual_habits: ["steps"]` (`OR`) while `poke_eligible` was `false` (`AND`). `respond_habit_sharing_request` and `revoke_habit_sharing` omit `_lock_profiles`, `_get_accepted_buddy_pair`, and `check_block_exists`.
- **Proposed Minimal Correction:** Mutate only `(actor, requester_id)` on sharing acceptance; switch `list_accepted_buddies` to `AND`; add buddy/block locks to sharing endpoints.

### F-11: Poke Daily Caps & Habit Evaluation Ignore Timezone (UTC Rollover); `Ping` Accepts Past Reschedule
- **Severity:** MEDIUM
- **Interaction ID:** `S51`, `S54`, `S55`, `S56`, `S58`
- **File & Line:** `services/buddy_ping_poke_service.py:1755-1775`, `1999-2130`, `2254-2320`, `2696-2716`
- **API:** `POST /api/poke/send`, `POST /api/ping/invitations/{ping_id}/respond`, `POST /api/admin/stage3/buddy-ping-poke/{policy_id}/transition`
- **Affected DB Table:** `public.poke_nudges`, `public.ping_invitations`, `public.buddy_ping_poke_policies`
- **Reproducible Scenario:** Call `POST /api/ping/invitations/{id}/respond` with `action="reschedule"`, `reschedule_proposed_at="2020-01-01T10:00:00+00:00"`.
- **Expected Behaviour:** Reject past reschedule timestamps (`422`); evaluate daily caps and habit metrics in recipient/request timezone (`ZoneInfo("Asia/Kolkata")`); validate matching target on idempotency replay; enforce maker-checker on policy transitions if required.
- **Actual Behaviour:** Returned **HTTP `200 OK`** persisting `2020-01-01T15:30:00+05:30`. `_evaluate_authoritative_habit_status` and `send_poke_nudge` daily caps use UTC `now.date()` / `'UTC'`, ignoring `prof.get("timezone")` and `body.timezone`; `uq_poke_nudges_idempotency` returns an earlier poke even if `recipient_user_id`/`habit_code` differ; `rollback` skips `assert_maker_checker`.
- **Proposed Minimal Correction:** Enforce future `reschedule_proposed_at > now(UTC)`, convert daily boundaries via `ZoneInfo`, verify idempotency payload match (`409` on mismatch), and confirm maker-checker policy for `rollback`.

### F-12: `trek_service.list_accepted_buddies()` Crashes With `KeyError: 'buddy_user_id'`
- **Severity:** HIGH
- **Interaction ID:** `S62`
- **File & Line:** `services/trek_service.py:720-745`, `services/buddy_ping_poke_service.py:971`, `repositories/trek.py:782-797`
- **API:** Trek accepted buddies (`services.trek_service.list_accepted_buddies`)
- **Affected DB Table:** `public.buddies`, `public.trek_pin_buddies`
- **Reproducible Scenario:** Invoke `trek_service.list_accepted_buddies(uA)` with at least one `ACCEPTED` buddy.
- **Expected Behaviour:** Returns formatted accepted buddies for Trek tagging.
- **Actual Behaviour:** Crashes with `KeyError: 'buddy_user_id'` because `buddy_ping_poke_service.list_accepted_buddies()` returns `"id": bid`; additionally `upsert_pin_buddy_tags` does not check `allow_memory_tagging`.
- **Proposed Minimal Correction:** Read `b.get("id")` in `trek_service.list_accepted_buddies()` and enforce `allow_memory_tagging`.

### F-13: Missing `story_reactions` Table Causes `Clap`/`Biceps` to Falsely Report HTTP `200` `isActive: true` Without Persistence
- **Severity:** CRITICAL
- **Interaction ID:** `A11`, `S26`, `S27` (Audit Scope #7)
- **File & Line:** `routers/stories.py:1682-1847`
- **API:** `POST /api/stories/{story_id}/reactions`
- **Affected DB Table:** `public.story_reactions`, `public.stories`
- **Reproducible Scenario:** Drop `public.story_reactions`, then POST `{"reaction_type": "clap", "active": true}` and `{"reaction_type": "biceps", "active": true}`.
- **Expected Behaviour:** Fail closed (`503 Service Unavailable`) when `story_reactions` table is missing for `clap`/`biceps`.
- **Actual Behaviour:** Both calls returned **HTTP `200 OK`** with `{"isActive": true, "count": 0, "isClapped": false, "clapCount": 0, "userReactions": ["like"]}` — phantom success with zero persistence.
- **Proposed Minimal Correction:** Raise `HTTPException(503)` when `not has_rx_table` and `reaction_type` in `("clap", "biceps")`.

### F-14: Story Reactions Lack Row Locking (Concurrent Counter Drift & Toggle Races) & Double-Count Alias Rows
- **Severity:** CRITICAL
- **Interaction ID:** `A11`, `S24`–`S29` (Audit Scope #6)
- **File & Line:** `routers/stories.py:1665-1847`, `388-490`
- **API:** `POST /api/stories/{story_id}/reactions`, `/like`, `/fire`
- **Affected DB Table:** `public.stories`, `public.story_reactions`, `public.story_likes`, `public.story_fires`, `public.user_identity_links`
- **Reproducible Scenario:** Send 3 concurrent `clap` (`active=True`) requests from distinct users, 6 concurrent `clap` toggles, or legacy `story_likes` for both canonical `uA` and linked alias `uAlias`.
- **Expected Behaviour:** Per-story row lock (`FOR UPDATE`), `clap_count = 3`, serialized toggles, and deduplicated canonical counts (`likesCount = 2`).
- **Actual Behaviour:** **3 persisted DB rows** in `story_reactions` produced returned counts `[1, 2, 2]` and final `stories.clap_count = 2`; 6 concurrent toggles returned `6/6` `isActive: true`; alias+canonical `story_likes` yielded `likesCount = 3` for 2 canonical users.
- **Proposed Minimal Correction:** `SELECT id FROM public.stories WHERE id=%s::uuid FOR UPDATE` inside `_apply_story_reaction`; `COUNT(DISTINCT canonical_user_id)` across unified/legacy tables; normalize alias rows during backfill.

### F-15: Moderation v5 DDL Entirely Missing (`500` on `/api/moderation/reports`); `STORY_COMMENT` Fails Closed (`422`); Disconnected `buddy_moderation_reports`
- **Severity:** CRITICAL
- **Interaction ID:** `S15`, `S35`, `S36`, `A15`
- **File & Line:** `routers/moderation.py:39-90`, `250-315`, `services/moderation_access.py:68-128`, `services/moderation_transactions.py:213-270`, `387-417`, `repositories/moderation.py:465-490`, `app/.../api_content_report_service.dart:19-20`
- **API:** `POST /api/moderation/reports`, `POST /api/moderation/appeals`, `POST /api/moderation/moderator/appeals/{id}/decide`, `GET /api/admin/stage3/buddy-ping-poke/reports`
- **Affected DB Table:** `moderation_reports`, `moderation_cases`, `moderation_categories`, `moderation_strikes`, `moderation_appeals` (missing); `buddy_moderation_reports`
- **Reproducible Scenario:** Enable `HT_MODERATION_B2_API_ENABLED=1` and POST `/api/moderation/reports` for a discover `STORY`, a non-buddy `friends`-only `STORY`, and a `STORY_COMMENT`.
- **Expected Behaviour:** All v5 tables/seeds exist (`201 Created`); `STORY_COMMENT` resolves & persists; non-buddy `friends` story returns `403`/`404`; `case_id` appeal approval reverts strikes/content state; `buddy_moderation_reports` supports triage.
- **Actual Behaviour:** Both `STORY` reports threw **HTTP `500`** (`UndefinedTable: relation "public.moderation_categories" does not exist`), without rejecting non-buddy `friends` story first; `STORY_COMMENT` returned `422 Report target type is not supported yet`; Flutter maps comment reports to `null`; `decide_appeal` for `case_id`/`action_id` updates neither strikes nor content state; `buddy_moderation_reports` has no resolve/dismiss admin endpoint.
- **Proposed Minimal Correction:** Add `20261219_08_moderation_v5_core.sql` DDL + seeds; implement `STORY_COMMENT` resolver & Flutter wiring; enforce story/profile privacy in `ModerationAccessService`; complete `case_id` appeal reversal and buddy report triage.

### F-16: Notification Forgery, Arbitrary `action_status` Mutation, Silent Type Coercion & Blocked Actors Visible
- **Severity:** HIGH
- **Interaction ID:** `S49`, `S59`–`S61`
- **File & Line:** `routers/notifications.py:76-106`, `135-238`, `274-342`, `routers/users.py:1145-1342`
- **API:** `GET/POST /api/notifications/`, `PATCH /api/notifications/{id}`, `GET /api/users/notifications`
- **Affected DB Table:** `public.ap_notifications`, `public.notifications`, `public.ap_request_items`
- **Reproducible Scenario:** Call `POST /api/notifications/` for self with forged `actor_id = uC`, `PATCH` with `action_status = "BOGUS_FREE_TEXT"`, and `GET /api/notifications/` with an `UNKNOWN_CUSTOM_TYPE` row from blocked `uB`.
- **Expected Behaviour:** Reject client-forged `POST` or restrict to trusted service caller; enum-validate `action_status`; surface/validate unknown types rather than silently coercing to `SOCIAL_NUDGE`; exclude blocked actors (`S49`); paginate & index `ap_notifications`.
- **Actual Behaviour:** `POST` returned `201`, `PATCH` returned `200`, `GET` coerced unknown type to `SOCIAL_NUDGE` and exposed blocked `uB`; `ap_notifications` runs unbounded without `(user_id, created_at)` index and misses `public.notifications`, `FOLLOW_REQUEST`, `SHARING_CONSENT_REQUESTED`, and `PING_RECEIVED` filters.
- **Proposed Minimal Correction:** Gate `POST /api/notifications/` behind internal/trusted service auth; enum-validate `action_status`; filter blocked actors; add pagination + index; unify `/api/notifications/` and `/api/users/notifications`.

### F-17: Double Migration Prefix Collisions (`20261219_05` & `20261218_03`), Missing RC3/RC4 Migrations & Unguarded Rollback
- **Severity:** CRITICAL
- **Interaction ID:** Audit Scope #10 & #12
- **File & Line:** `migrations/sql/20261219_05_story_reactions_closure.sql`, `_down.sql`, canonical RC4 `20261219_05_rc4_recovery_and_provenance_immutability.sql`, `DATABASE_MIGRATION_REVIEW.md`, `20261218_03_trek_full_stack.sql`
- **API / DB Table:** `public.story_reactions`, `public.stories`
- **Expected / Actual / Minimal Correction:** `20261219_05_story_reactions_closure.sql` collides with canonical RC4 (`05`), while OMS reserves `06`, and `20261218_03_buddy_ping_poke_closure.sql` collides with `20261218_03_trek_full_stack.sql`. Re-number reactions to `20261219_07_story_reactions_closure.sql` and Moderation v5 to `20261219_08_moderation_v5_core.sql`, normalize alias backfill, add `CHECK >= 0`, and add a live-data guard to `_down.sql`. See `MIGRATION_COLLISION_AND_ORDERING_PLAN.md`.

### F-18: Validation Scripts Mask Failed Interactions Inside Passing Groups & Leave Synthetic Fixtures Behind
- **Severity:** HIGH
- **Interaction ID:** Audit Scope #11 & #12
- **File & Line:** `validate_social_live_e2e.py:301-313`, `367-368`, `598-672`, `audit_social.py:1-90`, `tests/test_social_closure_a06_a15_and_e2e.py:81`
- **API / DB Table:** Validation harness & `healthtribe_social_validation_test`
- **Actual Behaviour:** `validate_social_live_e2e.py:642-655` recorded `True` for `S15_S35_S49_A11` and `ADMIN_MOD_STAGE3` despite `500` from `/api/moderation/reports`; `S60` checked only `GET /api/notifications/` == `200`; `S08`/`S09` checked only `GET /followers` == `200`; `S33`, concurrent reactions, missing `story_reactions`, and equal-rank pagination ties were untested; `audit_social.py` used mocks (`assertTrue(res)`); `test_social_closure_a06_a15_and_e2e.py:81` seeded invalid `"workouts"` habit code; and `healthtribe_social_validation_test` retains **24 uncleaned `sc_*` profiles**, `728 auth.users`, and `304 ap_notifications`.
- **Proposed Minimal Correction:** Replace grouped `record(...)` calls with strict per-interaction assertions that fail on `4xx`/`5xx`, add concurrency/negative/migration-gap tests, and fix fixture teardown.

### F-19: Database Constraints & Indexing Gaps Under Scale
- **Severity:** MEDIUM
- **Interaction ID:** Audit Scope #12
- **File & Line:** PostgreSQL `healthtribe_social_validation_test` schema (`buddies`, `ap_notifications`, `stories`, `profiles`)
- **Actual Behaviour:** `public.buddies` has **zero FK constraints**; `public.ap_notifications` has **only PK** (no `(user_id, created_at)` index); `public.stories` lacks `CHECK (clap_count >= 0)` / `CHECK (biceps_count >= 0)`; `pg_trgm` is not enabled.
- **Proposed Minimal Correction:** Add indexes, missing `CHECK >= 0` constraints, `pg_trgm` GIN search indexes, and orphan-safe FKs across the `20261219_07`/`08` migrations.

---

## 5. Safe Go/No-Go Closure Gate

1. Apply collision-free migration ordering: `04` (RC3) -> `05` (RC4) -> `06` (OMS H1) -> `07` (Social Story Reactions with `auth.users`/alias backfill, `CHECK >= 0`, guarded `_down.sql`) -> `08` (Moderation v5 DDL + seeds).
2. Fix reaction `FOR UPDATE` locking, fail-closed `503` without `story_reactions`, canonical deduplication, and `hide_likes` redaction.
3. Close private follow/count leaks, `user_blocks` gaps across `/requests/pending`, `/api/notifications/`, and legacy `/api/challenges-v2/buddy/*`, `allow_memory_tagging` enforcement, `trek_service` `KeyError`, habit-sharing consent directionality/`AND` parity, `STORY_COMMENT` reporting, and `search_public_people` canonical `total` + `id` tie-breaker + `pg_trgm`.
4. Replace grouped E2E assertions with fail-fast per-interaction checks and verify zero leftover fixture rows.
