# Backend Regression & Centralised Media Verification Report

## Database & Environment
- **Database:** Isolated local PostgreSQL 17 database `healthtribe_phase6_final_integration_test`
- **Runtime Port:** `8892` (`uvicorn main:app --host 0.0.0.0 --port 8892`)
- **Migrations Applied & Verified (`UP -> DOWN -> UP`):**
  - `20261218_07_unified_social_identity.sql` & `_down.sql`
  - `20261218_08_trek_admin_media_and_routes.sql` & `_down.sql`

## Executed Test Suites (`pytest`)
Command run cleanly with `PYTHONPATH=".:/Users/nirmalapanchole/health-tribe-integrations:/Users/nirmalapanchole/health-tribe-integrations/shopify"` against `healthtribe_phase6_final_integration_test`:
1. `tests/test_trek_admin_media_and_s3_storage.py`
2. `tests/test_trek_full_stack.py`
3. `tests/test_unified_social_identity_and_discovery.py`
4. `tests/test_buddy_ping_poke_e2e.py`
5. `tests/test_buddy_social_discovery_links.py`
6. `tests/test_public_profile_privacy.py`
7. `tests/test_relationship_status_endpoint.py`
8. `tests/test_social_list_block_authorization.py`
9. `tests/test_tribe_personalisation_and_seeding.py`
10. `tests/test_stories_friends_graph.py`
11. `tests/test_ucge_phase8_leaderboards_achievements.py`
12. `tests/test_official_challenge_overview.py`

**Observed Result:** **51 passed, 4 subtests passed, 0 failed** in `8.19s`.

## Key Assertions Verified
- Trek multi-photo upload, cover selection, caption/reorder edits, delete-with-orphan-cleanup (`LOCAL_STORAGE_ROOT`), XXE GPX rejection, valid GPX waypoint/geometry extraction (`route_verified_for_navigation = false`), optional-route publishing (`route_source_kind = "NONE"`), and Base64/`data:`/presigned URL rejection.
- `integrations/storage.py`: `list_objects` vs `list_object_paths` disambiguation, `private_asset_api_url` private bucket route coverage, `_brand_logo_url` fallback resolution, `POST /api/admin/upload` path traversal & unsafe SVG blocking, `POST /api/nutrition/chat/image` S3 upload persistence.
- Unified social identity `/api/social/*`: zero PII (`email`, `mobile_no`, internal secrets) across profiles, search, discover, participants, brands, tribe members, experts, leaderboards, and stories.
- Strict separation between Follow (`user_relationships`) and Buddy (`public.buddies`) / Ping / Poke / Habit sharing.

## Live `:8892` HTTP Verification
Authenticated OTP session against `http://127.0.0.1:8892` verified `HTTP 200 OK` with zero PII leakage for:
- `GET /api/social/people/discover?limit=5`
- `GET /api/social/people/search?q=aa`
- `GET /api/social/brands`
- `GET /api/v1/trek/catalogue?limit=5`
- `GET /api/social/profiles/tagged_89db52`
- `GET /api/tribes/{tribe_id}/members`
