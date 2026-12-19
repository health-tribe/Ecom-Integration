"""Independent read-only-against-repo adversarial probes against disposable DB."""
from __future__ import annotations

import concurrent.futures
import json
import os
import sys
import traceback
from contextlib import closing
from datetime import datetime, timedelta, timezone
from uuid import uuid4

BACKEND_ROOT = "/Users/nirmalapanchole/health-tribe-rc4-3-consolidation/backend"
sys.path.insert(0, BACKEND_ROOT)

DB_URL = "postgresql://nirmalapanchole@127.0.0.1:5432/healthtribe_rc4_3_audit_tmp"
os.environ["DATABASE_URL"] = DB_URL
os.environ["DIRECT_URL"] = DB_URL
os.environ["ENVIRONMENT"] = "test"
os.environ["PUBLIC_API_BASE_URL"] = "http://127.0.0.1:8895"
os.environ["HT_MODERATION_B2_API_ENABLED"] = "1"
os.environ["HT_MODERATION_MUTE_FEED_GUARD"] = "1"
os.environ["HT_MODERATION_CONTENT_READ_GUARD"] = "1"
os.environ["HT_MODERATION_INTERACTION_GUARD"] = "1"

import psycopg2
from fastapi.testclient import TestClient

from auth_deps import get_current_user, get_current_user_optional
from main import app


def get_conn():
    return psycopg2.connect(DB_URL)


def as_user(uid: str | None) -> None:
    app.dependency_overrides.clear()
    if uid is None:
        app.dependency_overrides[get_current_user_optional] = lambda: None
    else:
        app.dependency_overrides[get_current_user] = lambda: uid
        app.dependency_overrides[get_current_user_optional] = lambda: uid


def seed_user(cur, uid: str, name: str, uname: str, *, is_private: bool = False, followers_count: int = 0, created_at=None, tribe_key: str | None = None):
    email = f"{uname}@audit.test"
    phone = f"+9198{abs(hash(uid)) % 10**8:08d}"
    cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s) ON CONFLICT DO NOTHING", (uid, email))
    if created_at is not None:
        cur.execute(
            """
            INSERT INTO public.profiles (id, full_name, username, email, mobile_no, is_private, is_hidden_from_search, is_deactivated, is_deleted, followers_count, created_at, personal_tribe_key)
            VALUES (%s::uuid, %s, %s, %s, %s, %s, false, false, false, %s, %s, %s)
            ON CONFLICT (id) DO NOTHING
            """,
            (uid, name, uname, email, phone, is_private, followers_count, created_at, tribe_key),
        )
    else:
        cur.execute(
            """
            INSERT INTO public.profiles (id, full_name, username, email, mobile_no, is_private, is_hidden_from_search, is_deactivated, is_deleted, followers_count, personal_tribe_key)
            VALUES (%s::uuid, %s, %s, %s, %s, %s, false, false, false, %s, %s)
            ON CONFLICT (id) DO NOTHING
            """,
            (uid, name, uname, email, phone, is_private, followers_count, tribe_key),
        )


def run():
    results = {}
    with closing(get_conn()) as conn:
        conn.autocommit = True
        with conn.cursor() as cur:
            # Ensure core test users
            uA = str(uuid4())
            uB = str(uuid4())
            uC = str(uuid4())
            uAlias = str(uuid4())
            uPriv = str(uuid4())
            for uid, nm, un, priv, tk in [
                (uA, "Audit User A", f"aud_a_{uA[:6]}", False, "super_movers"),
                (uB, "Audit User B", f"aud_b_{uB[:6]}", False, "super_movers"),
                (uC, "Audit Stranger C", f"aud_c_{uC[:6]}", False, None),
                (uAlias, "Audit User A Alias", f"aud_alias_{uAlias[:6]}", False, None),
                (uPriv, "Audit Private P", f"aud_priv_{uPriv[:6]}", True, None),
            ]:
                seed_user(cur, uid, nm, un, is_private=priv, tribe_key=tk)

            # Link uAlias -> uA in user_identity_links
            cur.execute(
                """
                INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, normalized_identifier, is_verified, is_active)
                VALUES (%s::uuid, %s::uuid, 'email', %s, true, true)
                ON CONFLICT (auth_user_id) DO NOTHING
                """,
                (uAlias, uA, f"alias_{uA[:8]}@audit.test"),
            )

            # Seed story by uA (friends audience) and discover story with hide_likes=True
            story_friends = str(uuid4())
            story_disc = str(uuid4())
            story_tribe_muted = str(uuid4())
            cur.execute(
                """
                INSERT INTO public.stories (id, user_id, caption, audience, image_urls, hide_likes)
                VALUES
                    (%s::uuid, %s::uuid, 'Friends only story', 'friends', '["https://example.com/a.jpg"]'::jsonb, false),
                    (%s::uuid, %s::uuid, 'Discover hidden likes', 'discover', '["https://example.com/b.jpg"]'::jsonb, true),
                    (%s::uuid, %s::uuid, 'Tribe muted story', 'discover', '["https://example.com/c.jpg"]'::jsonb, false)
                """,
                (story_friends, uA, story_disc, uA, story_tribe_muted, uB),
            )
            # uA follows/follower only? uC follows uA via user_follows (not buddy)
            cur.execute("INSERT INTO public.user_follows (follower_id, following_id) VALUES (%s::uuid, %s::uuid)", (uPriv, uC))
            cur.execute("INSERT INTO public.user_relationships (follower_id, following_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED')", (uC, uA))
            # uPriv has a follower uB and follows uC
            cur.execute("INSERT INTO public.user_relationships (follower_id, following_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED')", (uB, uPriv))
            # Pending follow request from blocked uC -> uA
            cur.execute("INSERT INTO public.user_relationships (follower_id, following_id, status) VALUES (%s::uuid, %s::uuid, 'PENDING')", (uB, uA))
            cur.execute("INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id) VALUES (%s::uuid, %s::uuid)", (uA, uB))

            # Duplicate legacy like from alias UUID + canonical UUID on story_disc
            cur.execute("INSERT INTO public.story_likes (story_id, user_id) VALUES (%s::uuid, %s::uuid), (%s::uuid, %s::uuid)", (story_disc, uC, story_disc, uAlias))
            cur.execute("INSERT INTO public.story_reactions (story_id, user_id, reaction_type) VALUES (%s::uuid, %s::uuid, 'like')", (story_disc, uC))

            # Mute uB by uA for tribe story check
            cur.execute("INSERT INTO public.user_mutes (muter_user_id, muted_user_id) VALUES (%s::uuid, %s::uuid)", (uA, uB))

    client = TestClient(app, raise_server_exceptions=False)

    # Probe 1: hide_likes exposure & canonical duplicate count in story serialization
    as_user(uC)
    r_disc = client.get("/api/stories/discover")
    disc_match = [s for s in r_disc.json() if s["id"] == story_disc]
    results["1_hide_likes_and_dup"] = {
        "status": r_disc.status_code,
        "story": disc_match[0] if disc_match else None,
    }

    # Probe 2: Friends-audience story accessible to follower-only uC (vs RLS buddies-only policy)
    r_friends_viewer_c = client.get(f"/api/stories/{story_friends}")
    results["2_friends_story_by_follower_only"] = {
        "status": r_friends_viewer_c.status_code,
        "body": r_friends_viewer_c.json() if r_friends_viewer_c.status_code == 200 else r_friends_viewer_c.text,
    }

    # Probe 3: Personal tribe stories bypasses user_mutes
    as_user(uA)
    r_tribe = client.get("/api/tribes/personal/stories")
    results["3_tribe_stories_muted_user"] = {
        "status": r_tribe.status_code,
        "contains_muted_uB_story": any(s["id"] == story_tribe_muted for s in (r_tribe.json() if isinstance(r_tribe.json(), list) else [])),
    }

    # Probe 4: Tagging consent ignored (allow_memory_tagging=false)
    with closing(get_conn()) as conn:
        conn.autocommit = True
        with conn.cursor() as cur:
            # Make uA and uC accepted buddies with allow_memory_tagging=false for uC
            cur.execute("INSERT INTO public.buddies (user_id, buddy_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED')", (uA, uC))
            cur.execute(
                """
                INSERT INTO public.buddy_consent_preferences (owner_user_id, buddy_user_id, allow_activity_invitations, allow_habit_nudges, allow_memory_tagging, shared_habit_scopes)
                VALUES (%s::uuid, %s::uuid, true, false, false, '[]'::jsonb), (%s::uuid, %s::uuid, true, false, false, '[]'::jsonb)
                ON CONFLICT (owner_user_id, buddy_user_id) DO UPDATE SET allow_memory_tagging = false
                """,
                (uC, uA, uA, uC),
            )
    as_user(uA)
    r_tag = client.post("/api/stories/", json={
        "caption": "Tagging uC despite allow_memory_tagging=false",
        "audience": "friends",
        "image_urls": ["https://example.com/tag.jpg"],
        "tagged_user_ids": [uC],
    })
    results["4_tag_consent_ignored"] = {
        "status": r_tag.status_code,
        "taggedUsers": r_tag.json().get("taggedUsers") if r_tag.status_code in (200, 201) else r_tag.text,
    }

    # Probe 5: Private profile followers/following/counts & pending blocked request leak
    app.dependency_overrides.clear()
    r_priv_unauth_followers = client.get(f"/api/users/{uPriv}/followers")
    r_priv_unauth_counts = client.get(f"/api/users/{uPriv}/follow-counts")
    as_user(uC)
    r_priv_stranger_followers = client.get(f"/api/users/{uPriv}/followers")
    as_user(uA)
    r_pending_blocked = client.get("/api/users/requests/pending")
    results["5_privacy_and_follow_leaks"] = {
        "unauth_followers_status": r_priv_unauth_followers.status_code,
        "unauth_followers_count": len(r_priv_unauth_followers.json()) if isinstance(r_priv_unauth_followers.json(), list) else r_priv_unauth_followers.json(),
        "unauth_counts_status": r_priv_unauth_counts.status_code,
        "unauth_counts_body": r_priv_unauth_counts.json(),
        "stranger_followers_status": r_priv_stranger_followers.status_code,
        "stranger_followers_body": r_priv_stranger_followers.json(),
        "pending_includes_blocked_uB": any(x.get("user", {}).get("id") == uB for x in r_pending_blocked.json()),
    }

    # Probe 6: discover exclude_following=true ignores user_follows
    as_user(uPriv)
    r_disc_people = client.get("/api/social/people/discover?limit=50&exclude_following=true")
    results["6_discover_exclude_following_ignores_user_follows"] = {
        "status": r_disc_people.status_code,
        "uC_still_in_discover": any(item["user_id"] == uC for item in r_disc_people.json().get("items", [])),
    }

    # Probe 7: Legacy challenges-v2 buddy request bypasses user_blocks
    as_user(uB)
    r_leg_buddy = client.post("/api/challenges-v2/buddy/request", json={"buddy_id": uPriv})
    r_leg_blocked = client.post("/api/challenges-v2/buddy/request", json={"buddy_id": uA})
    results["7_legacy_buddy_routes_bypass_blocks"] = {
        "legacy_request_blocked_uB_to_uA_status": r_leg_blocked.status_code,
        "legacy_request_blocked_body": r_leg_blocked.text,
        "legacy_request_uB_to_uPriv_status": r_leg_buddy.status_code,
    }

    # Probe 8: Habit sharing request directionality mutation & list_accepted_buddies OR vs poke AND
    # uA has allow_habit_nudges=False; uA sends sharing request to uC; uC accepts!
    as_user(uA)
    r_share_req = client.post(f"/api/buddy/{uC}/sharing-request", json={"requested_habits": ["steps"]})
    req_id = r_share_req.json().get("id") if r_share_req.status_code in (200, 201) else None
    as_user(uC)
    r_share_acc = client.post(f"/api/buddy/sharing-requests/{req_id}/respond", json={"action": "accept"}) if req_id else None
    with closing(get_conn()) as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT owner_user_id::text, buddy_user_id::text, allow_habit_nudges, shared_habit_scopes FROM public.buddy_consent_preferences WHERE (owner_user_id=%s::uuid AND buddy_user_id=%s::uuid) OR (owner_user_id=%s::uuid AND buddy_user_id=%s::uuid)",
                (uA, uC, uC, uA),
            )
            consent_rows = cur.fetchall()
            # Now uA revokes ONLY their own consent? Actually let's test revoke and inspect OR vs AND
    as_user(uA)
    r_revoke = client.post(f"/api/buddy/{uC}/revoke-sharing")
    r_buddy_list = client.get("/api/buddy/list")
    r_poke_elig = client.get("/api/poke/eligible")
    results["8_habit_sharing_directionality_and_revoke"] = {
        "share_req_status": r_share_req.status_code,
        "share_acc_status": r_share_acc.status_code if r_share_acc else None,
        "consent_rows_after_accept": consent_rows,
        "revoke_status": r_revoke.status_code,
        "uC_mutual_habits_in_buddy_list_after_revoke": [b.get("mutual_habits") for b in r_buddy_list.json().get("items", []) if b.get("id") == uC],
        "uC_poke_eligible_after_revoke": [b.get("poke_eligible") for b in r_poke_elig.json().get("items", []) if b.get("id") == uC],
    }

    # Probe 9: Trek list_accepted_buddies crash
    from services import trek_service
    try:
        trek_buddies = trek_service.list_accepted_buddies(uA)
        results["9_trek_list_accepted_buddies"] = {"ok": True, "len": len(trek_buddies)}
    except Exception as exc:
        results["9_trek_list_accepted_buddies"] = {"ok": False, "error": f"{type(exc).__name__}: {exc}"}

    # Probe 10: Ping reschedule with past timestamp
    as_user(uA)
    r_ping_create = client.post("/api/ping/invitations", json={
        "recipient_user_id": uC,
        "category_code": "walk",
        "title": "Walk test",
        "schedule_mode": "flexible",
    })
    ping_id = r_ping_create.json().get("id") if r_ping_create.status_code in (200, 201) else None
    as_user(uC)
    r_ping_resched = client.post(f"/api/ping/invitations/{ping_id}/respond", json={
        "action": "reschedule",
        "reschedule_proposed_at": "2020-01-01T10:00:00+00:00",
    }) if ping_id else None
    results["10_ping_past_reschedule"] = {
        "create_status": r_ping_create.status_code,
        "resched_status": r_ping_resched.status_code if r_ping_resched else None,
        "resched_proposed_at": r_ping_resched.json().get("reschedule_proposed_at") if r_ping_resched and r_ping_resched.status_code == 200 else None,
    }

    # Probe 11: Notifications forgery, arbitrary action_status, silent type coercion, blocked actor visible
    as_user(uA)
    r_notif_forge = client.post("/api/notifications/", json={
        "user_id": uA,
        "actor_id": uC,
        "notification_type": "BUDDY_ACCEPTED",
        "title": "Forged",
        "body": "Forged actor",
    })
    forged_id = r_notif_forge.json().get("id") if r_notif_forge.status_code in (200, 201) else None
    r_notif_patch = client.patch(f"/api/notifications/{forged_id}", json={"action_status": "BOGUS_FREE_TEXT"}) if forged_id else None
    with closing(get_conn()) as conn:
        conn.autocommit = True
        with conn.cursor() as cur:
            cur.execute(
                """
                INSERT INTO public.ap_notifications (user_id, actor_id, notification_type, title, body)
                VALUES (%s::uuid, %s::uuid, 'UNKNOWN_CUSTOM_TYPE', 'UnknownType', 'From blocked uB')
                """,
                (uA, uB),
            )
    r_notif_list = client.get("/api/notifications/")
    notifs = r_notif_list.json() if isinstance(r_notif_list.json(), list) else []
    results["11_notifications_bugs"] = {
        "forge_self_status": r_notif_forge.status_code,
        "patch_bogus_action_status": r_notif_patch.status_code if r_notif_patch else None,
        "patch_body_action_status": r_notif_patch.json().get("action_status") if r_notif_patch else None,
        "unknown_type_coerced_to": [n.get("notification_type") for n in notifs if n.get("title") == "UnknownType"],
        "blocked_actor_uB_visible": any(n.get("actor_id") == uB for n in notifs),
    }

    # Probe 12: Moderation B2 API 500 on missing v5 DDL & 422 on STORY_COMMENT
    as_user(uA)
    try:
        r_mod_story = client.post("/api/moderation/reports", json={
            "target_type": "STORY",
            "target_id": story_disc,
            "category_code": "spam",
        })
        mod_story_res = {"status": r_mod_story.status_code, "body": r_mod_story.text[:250]}
    except Exception as exc:
        mod_story_res = {"exception": f"{type(exc).__name__}: {exc}"}
    r_mod_comment = client.post("/api/moderation/reports", json={
        "target_type": "STORY_COMMENT",
        "target_id": str(uuid4()),
        "category_code": "spam",
    })
    results["12_moderation_v5_and_comment"] = {
        "story_report": mod_story_res,
        "comment_report": {"status": r_mod_comment.status_code, "body": r_mod_comment.text},
    }

    # Probe 13: Concurrent clap reaction toggle race & active=True counter overwrite
    def do_clap(idx: int):
        c = TestClient(app, raise_server_exceptions=False)
        return c.post(f"/api/stories/{story_disc}/reactions", json={"reaction_type": "clap"}).json()

    as_user(uC)
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as ex:
        conc_toggle_res = list(ex.map(do_clap, range(6)))
    with closing(get_conn()) as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT COUNT(*) FROM public.story_reactions WHERE story_id=%s::uuid AND reaction_type='clap'", (story_disc,))
            db_clap_rows = cur.fetchone()[0]
            cur.execute("SELECT clap_count FROM public.stories WHERE id=%s::uuid", (story_disc,))
            db_story_clap_count = cur.fetchone()[0]
    results["13_concurrent_clap_toggle"] = {
        "isActive_sequence": [x.get("isActive") for x in conc_toggle_res],
        "counts_returned": [x.get("count") for x in conc_toggle_res],
        "db_clap_rows": db_clap_rows,
        "db_story_clap_count": db_story_clap_count,
    }

    # Probe 14: Search tie-breaker pagination duplicate/skip & total overcount on 120 identical-rank rows + alias duplicate + EXPLAIN ANALYZE
    t_same = datetime(2026, 12, 19, 10, 0, 0, tzinfo=timezone.utc)
    with closing(get_conn()) as conn:
        conn.autocommit = True
        with conn.cursor() as cur:
            # Make uAlias share the same name pattern 'audtie_' so SQL matches both uAlias and canon
            canon_x = str(uuid4())
            alias_x = str(uuid4())
            seed_user(cur, canon_x, "audtie canonical", f"audtie_canon_{canon_x[:6]}", followers_count=5, created_at=t_same)
            seed_user(cur, alias_x, "audtie alias", f"audtie_alias_{alias_x[:6]}", followers_count=5, created_at=t_same)
            cur.execute(
                "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, normalized_identifier, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'email', %s, true, true)",
                (alias_x, canon_x, f"tx_{alias_x[:8]}@audit.test"),
            )
            for i in range(120):
                uid = str(uuid4())
                seed_user(cur, uid, f"audtie member {i:03d}", f"audtie_m_{i:03d}_{uid[:4]}", followers_count=5, created_at=t_same)
            cur.execute(
                """
                EXPLAIN (ANALYZE, BUFFERS)
                SELECT id::text, COUNT(*) OVER() AS total_count
                FROM public.profiles
                WHERE COALESCE(is_deleted, false) = false
                  AND COALESCE(is_deactivated, false) = false
                  AND COALESCE(is_hidden_from_search, false) = false
                  AND (LOWER(COALESCE(full_name, '')) LIKE %s ESCAPE '\\' OR LOWER(COALESCE(username, '')) LIKE %s ESCAPE '\\')
                ORDER BY followers_count DESC, created_at DESC
                OFFSET 0 LIMIT 101
                """,
                ("%audtie%", "%audtie%"),
            )
            explain_lines = [r[0] for r in cur.fetchall()]
    as_user(uA)
    p1 = client.get("/api/social/people/search?q=audtie&page=1&limit=20").json()
    p2 = client.get("/api/social/people/search?q=audtie&page=2&limit=20").json()
    p1_ids = [x["user_id"] for x in p1["items"]]
    p2_ids = [x["user_id"] for x in p2["items"]]
    results["14_search_total_and_tiebreaker"] = {
        "page1_total": p1["total"],
        "page2_total": p2["total"],
        "total_changed_between_pages": p1["total"] != p2["total"],
        "overlap_between_p1_and_p2": sorted(set(p1_ids) & set(p2_ids)),
        "explain_search_top3": explain_lines[:5],
    }

    # Probe 15: Missing story_reactions migration false success!
    with closing(get_conn()) as conn:
        conn.autocommit = True
        with conn.cursor() as cur:
            cur.execute("DROP TABLE public.story_reactions CASCADE")
    as_user(uC)
    r_missing_clap = client.post(f"/api/stories/{story_disc}/reactions", json={"reaction_type": "clap", "active": True})
    r_missing_biceps = client.post(f"/api/stories/{story_disc}/reactions", json={"reaction_type": "biceps", "active": True})
    with closing(get_conn()) as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT clap_count, biceps_count FROM public.stories WHERE id=%s::uuid", (story_disc,))
            story_counts_after = cur.fetchone()
    results["15_missing_story_reactions_table"] = {
        "clap_status": r_missing_clap.status_code,
        "clap_body": r_missing_clap.json(),
        "biceps_status": r_missing_biceps.status_code,
        "biceps_body": r_missing_biceps.json(),
        "db_story_clap_biceps_count": story_counts_after,
    }

    print(json.dumps(results, indent=2, default=str))


if __name__ == "__main__":
    run()
